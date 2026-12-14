#!/usr/bin/env python3
"""Panel-owned Sonora IPC relay. Control enters only via the parent's stdio pipe."""
import argparse
import asyncio
import contextlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys

READ_OPS = {'status', 'queue', 'search', 'lyrics', 'providers'}
WRITE_OPS = {'switch_provider', 'play_link', 'play_next_link', 'add_link', 'play_local', 'like', 'mute', 'launch'}
OPS = READ_OPS | WRITE_OPS
KINDS = {'', 'song', 'album', 'artist', 'playlist'}
LOCAL_ACTIONS = {'play', 'play-next', 'add'}
IDENT = re.compile(r'[A-Za-z0-9_-]{1,64}')
SLUG = re.compile(r'[a-z0-9_-]{1,32}')
LINK = re.compile(r'https?://[^\s\x00-\x20]{1,500}')


def clean_text(value, limit=512):
    if not isinstance(value, str):
        return ''
    return value[:limit]


def find_sonora_bin():
    local = Path.home() / '.local/bin/sonora'
    if local.is_file() and os.access(local, os.X_OK):
        return str(local)
    found = shutil.which('sonora')
    if found:
        return found
    system = Path('/usr/bin/sonora')
    if system.is_file() and os.access(system, os.X_OK):
        return str(system)
    return ''


def normalize_track(raw):
    if not isinstance(raw, dict):
        return None
    artists = raw.get('artists')
    if isinstance(artists, list):
        artist_list = [clean_text(a, 128) for a in artists[:16] if isinstance(a, str) and a]
    elif isinstance(artists, str) and artists:
        artist_list = [clean_text(artists, 256)]
    else:
        artist_list = []
    return {
        'id': clean_text(raw.get('id'), 128) if isinstance(raw.get('id'), str) else '',
        'title': clean_text(raw.get('title') or 'Untitled', 256),
        'artist': ', '.join(artist_list),
        'artists': artist_list,
        'album': clean_text(raw.get('album'), 256),
        'cover': clean_text(raw.get('cover'), 512) if isinstance(raw.get('cover'), str) else '',
        'duration': max(0, int(raw.get('duration') or 0)) if isinstance(raw.get('duration'), (int, float)) else 0,
    }


def normalize_current(raw):
    if raw is None:
        return None
    if not isinstance(raw, dict):
        raise ValueError('invalid_current')
    track = normalize_track(raw.get('track'))
    if track is None:
        return None
    origin = raw.get('origin')
    origin_obj = None
    if isinstance(origin, dict):
        origin_obj = {
            'kind': clean_text(origin.get('kind'), 32),
            'id': clean_text(origin.get('id'), 128),
            'name': clean_text(origin.get('name'), 256) if isinstance(origin.get('name'), str) else '',
        }
    return {
        'state': clean_text(raw.get('state'), 32),
        'track': track,
        'position': max(0, int(raw.get('position') or 0)) if isinstance(raw.get('position'), (int, float)) else 0,
        'volume': max(0, min(100, int(raw.get('volume') or 0))) if isinstance(raw.get('volume'), (int, float)) else 0,
        'shuffle': bool(raw.get('shuffle')),
        'repeat': clean_text(raw.get('repeat'), 16),
        'provider': clean_text(raw.get('provider'), 32) if isinstance(raw.get('provider'), str) else '',
        'liked': bool(raw.get('liked')),
        'origin': origin_obj,
    }


def normalize_queue(raw):
    if not isinstance(raw, dict):
        raise ValueError('invalid_queue')

    def entry(item, section):
        if not isinstance(item, dict):
            return None
        track = normalize_track(item.get('track'))
        if track is None:
            return None
        return {
            'section': section,
            'kind': clean_text(item.get('kind') or 'context', 32),
            'title': track['title'],
            'name': track['title'],
            'artist': track['artist'],
            'artists': track['artists'],
            'album': track['album'],
            'cover': track['cover'],
            'duration': track['duration'],
            'id': track['id'],
        }

    previous = [e for e in (entry(x, 'previous') for x in (raw.get('previous') or [])[:100]) if e]
    current = entry(raw.get('current'), 'current')
    upcoming = [e for e in (entry(x, 'upcoming') for x in (raw.get('upcoming') or [])[:100]) if e]
    return {
        'previous': previous,
        'current': current,
        'upcoming': upcoming,
        'truncated': bool(raw.get('truncated')),
    }


def normalize_search(raw):
    if not isinstance(raw, list):
        raise ValueError('invalid_search')
    hits = []
    for item in raw[:50]:
        if not isinstance(item, dict):
            continue
        link = item.get('link')
        if not isinstance(link, str) or not LINK.fullmatch(link):
            continue
        hits.append({
            'kind': clean_text(item.get('kind') or 'song', 32),
            'title': clean_text(item.get('title') or 'Untitled', 256),
            'name': clean_text(item.get('title') or 'Untitled', 256),
            'by': clean_text(item.get('by'), 256),
            'artist': clean_text(item.get('by'), 256),
            'duration': max(0, int(item.get('duration'))) if isinstance(item.get('duration'), (int, float)) else None,
            'link': link,
        })
    return hits


def normalize_lyrics(raw):
    if not isinstance(raw, dict):
        raise ValueError('invalid_lyrics')

    def line_obj(entry):
        if not isinstance(entry, dict):
            return None
        start_ms = entry.get('start_ms')
        return {
            'start_ms': int(start_ms) if isinstance(start_ms, (int, float)) else None,
            'text': clean_text(entry.get('text'), 512),
            'romanized': clean_text(entry.get('romanized'), 512) if isinstance(entry.get('romanized'), str) else '',
        }

    lines = [l for l in (line_obj(x) for x in (raw.get('lines') or [])[:500]) if l]
    return {
        'state': clean_text(raw.get('state') or 'idle', 32),
        'source': clean_text(raw.get('source'), 64) if isinstance(raw.get('source'), str) else '',
        'instrumental': bool(raw.get('instrumental')),
        'synced': bool(raw.get('synced')),
        'current': line_obj(raw.get('current')),
        'next': line_obj(raw.get('next')),
        'lines': lines,
        'truncated': bool(raw.get('truncated')),
    }


def normalize_providers(raw):
    if not isinstance(raw, list):
        raise ValueError('invalid_providers')
    items = []
    for item in raw[:32]:
        if not isinstance(item, dict):
            continue
        slug = item.get('slug')
        if not isinstance(slug, str) or not SLUG.fullmatch(slug):
            continue
        items.append({
            'slug': slug,
            'stored': bool(item.get('stored')),
            'current': bool(item.get('current')),
        })
    return items


def validate_request(data):
    if not isinstance(data, dict) or not isinstance(data.get('id'), str) or not IDENT.fullmatch(data['id']):
        raise ValueError('invalid_request_id')
    op = data.get('op')
    if not isinstance(op, str) or op not in OPS:
        raise ValueError('unsupported_operation')
    args = data.get('args') or {}
    if not isinstance(args, dict):
        raise ValueError('invalid_arguments')

    if op == 'search':
        query = args.get('query', '')
        kind = args.get('kind', '')
        limit = args.get('limit', 25)
        if not isinstance(query, str) or not 1 <= len(query.strip()) <= 200 or '\x00' in query:
            raise ValueError('invalid_query')
        if not isinstance(kind, str) or kind not in KINDS:
            raise ValueError('invalid_kind')
        if type(limit) is not int or not 1 <= limit <= 30:
            raise ValueError('invalid_limit')
        return data['id'], op, {'query': query.strip(), 'kind': kind, 'limit': limit}

    if op == 'switch_provider':
        slug = args.get('slug', '')
        if not isinstance(slug, str) or not SLUG.fullmatch(slug):
            raise ValueError('invalid_provider')
        return data['id'], op, {'slug': slug}

    if op in {'play_link', 'play_next_link', 'add_link'}:
        link = args.get('link', '')
        if not isinstance(link, str) or not LINK.fullmatch(link):
            raise ValueError('invalid_link')
        return data['id'], op, {'link': link}

    if op == 'play_local':
        query = args.get('query', '')
        kind = args.get('kind', 'song')
        action = args.get('action', 'play')
        if not isinstance(query, str) or not 1 <= len(query.strip()) <= 200 or '\x00' in query:
            raise ValueError('invalid_query')
        if not isinstance(kind, str) or kind not in (KINDS - {''}):
            raise ValueError('invalid_kind')
        if not isinstance(action, str) or action not in LOCAL_ACTIONS:
            raise ValueError('invalid_action')
        return data['id'], op, {'query': query.strip(), 'kind': kind, 'action': action}

    if args:
        raise ValueError('unexpected_arguments')
    return data['id'], op, {}


class SonoraBridge:
    def __init__(self, binary, emit=None):
        self.binary = binary
        self.emit = emit or self.stdout
        self.connected = False
        self.connection_status = 'Sonora is not installed' if not binary else 'Sonora is not running'
        self.current = None
        self.providers = []
        self.lock = asyncio.Lock()

    @staticmethod
    def stdout(value):
        sys.stdout.write(json.dumps(value, separators=(',', ':'), ensure_ascii=False) + '\n')
        sys.stdout.flush()

    def state_event(self):
        return {
            'event': 'status',
            'installed': bool(self.binary),
            'connected': self.connected,
            'connectionStatus': self.connection_status,
            'current': self.current,
            'providers': self.providers,
        }

    async def exec_cli(self, *args, timeout=12.0):
        if not self.binary:
            raise ValueError('sonora_not_installed')
        proc = await asyncio.create_subprocess_exec(
            self.binary,
            *args,
            stdin=asyncio.subprocess.DEVNULL,
            stdout=asyncio.subprocess.PIPE,
            stderr=asyncio.subprocess.PIPE,
        )
        try:
            stdout, stderr = await asyncio.wait_for(proc.communicate(), timeout=timeout)
        except asyncio.TimeoutError:
            with contextlib.suppress(ProcessLookupError):
                proc.kill()
            await proc.wait()
            raise ValueError('provider_timeout')
        if len(stdout) > 512 * 1024:
            raise ValueError('response_too_large')
        if proc.returncode == 3:
            raise ValueError('sonora_not_running')
        if proc.returncode != 0:
            msg = stderr.decode('utf-8', errors='replace').strip()
            if 'no account' in msg.lower():
                raise ValueError('no_account')
            if 'nothing found' in msg.lower():
                raise ValueError('nothing_found')
            if 'another provider' in msg.lower():
                raise ValueError('wrong_provider')
            raise ValueError('provider_error')
        return stdout.decode('utf-8', errors='replace').strip()

    async def refresh_status(self, force_emit=False):
        if not self.binary:
            if force_emit:
                self.emit(self.state_event())
            return
        was_connected = self.connected
        prev_current = self.current
        prev_providers = self.providers
        try:
            raw_cur = await self.exec_cli('--json', 'current', timeout=4.0)
            cur = normalize_current(json.loads(raw_cur)) if raw_cur else None
            raw_prov = await self.exec_cli('--json', 'providers', timeout=4.0)
            provs = normalize_providers(json.loads(raw_prov)) if raw_prov else []
            self.connected = True
            active_slug = next((p['slug'] for p in provs if p.get('current')), '')
            self.connection_status = f'connected ({active_slug})' if active_slug else 'connected'
            self.current = cur
            self.providers = provs
        except ValueError as err:
            self.connected = False
            self.current = None
            self.providers = []
            self.connection_status = 'Sonora is not running' if str(err) == 'sonora_not_running' else 'Sonora unavailable'
        except json.JSONDecodeError:
            self.connected = False
            self.current = None
            self.providers = []
            self.connection_status = 'Sonora returned invalid JSON'

        if force_emit or was_connected != self.connected or prev_current != self.current or prev_providers != self.providers:
            self.emit(self.state_event())

    async def rpc(self, data):
        request_id = data.get('id', '') if isinstance(data, dict) else ''
        try:
            request_id, op, args = validate_request(data)
            if op == 'launch':
                if not self.binary:
                    raise ValueError('sonora_not_installed')
                if not self.connected:
                    subprocess.Popen(
                        [self.binary],
                        stdin=subprocess.DEVNULL,
                        stdout=subprocess.DEVNULL,
                        stderr=subprocess.DEVNULL,
                        start_new_session=True,
                    )
                await asyncio.sleep(0.4)
                await self.refresh_status(force_emit=True)
                return {'id': request_id, 'ok': True, 'op': op, 'result': {'launched': True}}

            if op == 'status':
                await self.refresh_status(force_emit=True)
                return {'id': request_id, 'ok': True, 'op': op, 'result': self.state_event()}

            async with self.lock:
                if op == 'queue':
                    raw = await self.exec_cli('--json', 'queue')
                    result = normalize_queue(json.loads(raw))
                elif op == 'search':
                    cmd = ['--json', 'search', '-n', str(args['limit'])]
                    if args['kind']:
                        cmd += ['-t', args['kind']]
                    cmd += ['--', args['query']]
                    raw = await self.exec_cli(*cmd, timeout=15.0)
                    result = normalize_search(json.loads(raw)) if raw else []
                elif op == 'lyrics':
                    raw = await self.exec_cli('--json', 'lyrics')
                    result = normalize_lyrics(json.loads(raw))
                elif op == 'providers':
                    raw = await self.exec_cli('--json', 'providers')
                    result = normalize_providers(json.loads(raw))
                    self.providers = result
                elif op == 'switch_provider':
                    await self.exec_cli('provider', args['slug'], timeout=12.0)
                    await self.refresh_status(force_emit=True)
                    result = {'provider': args['slug']}
                elif op == 'play_link':
                    await self.exec_cli('play', '--', args['link'], timeout=15.0)
                    await self.refresh_status(force_emit=True)
                    result = {'accepted': True}
                elif op == 'play_next_link':
                    await self.exec_cli('play-next', '--', args['link'], timeout=15.0)
                    result = {'accepted': True}
                elif op == 'add_link':
                    await self.exec_cli('add', '--', args['link'], timeout=15.0)
                    result = {'accepted': True}
                elif op == 'play_local':
                    await self.exec_cli(
                        args['action'], '-s', args['query'], '-t', args['kind'], '--local',
                        timeout=12.0,
                    )
                    await self.refresh_status(force_emit=True)
                    result = {'accepted': True}
                elif op == 'like':
                    raw = await self.exec_cli('--json', 'like', 'toggle')
                    liked = bool(json.loads(raw))
                    await self.refresh_status(force_emit=True)
                    result = {'liked': liked}
                elif op == 'mute':
                    raw = await self.exec_cli('--json', 'mute', 'toggle')
                    muted = bool(json.loads(raw))
                    result = {'muted': muted}
                else:
                    raise ValueError('unsupported_operation')
            return {'id': request_id, 'ok': True, 'op': op, 'result': result}
        except (ValueError, json.JSONDecodeError, OSError) as err:
            code = str(err) if isinstance(err, ValueError) else 'provider_error'
            return {
                'id': request_id[:64] if isinstance(request_id, str) else '',
                'ok': False,
                'error': code,
            }

    async def monitor(self):
        while True:
            await self.refresh_status(force_emit=False)
            await asyncio.sleep(2.0 if not self.connected else 3.0)

    async def stdin(self):
        reader = asyncio.StreamReader(limit=8192)
        protocol = asyncio.StreamReaderProtocol(reader)
        await asyncio.get_running_loop().connect_read_pipe(lambda: protocol, sys.stdin.buffer)
        while True:
            try:
                line = await reader.readline()
            except ValueError:
                break
            if not line:
                break
            try:
                data = json.loads(line)
            except ValueError:
                self.emit({'ok': False, 'error': 'invalid_json'})
                continue
            self.emit(await self.rpc(data))


async def main_async():
    bridge = SonoraBridge(find_sonora_bin())
    await bridge.refresh_status(force_emit=True)
    monitor = asyncio.create_task(bridge.monitor())
    try:
        await bridge.stdin()
    finally:
        monitor.cancel()
        with contextlib.suppress(asyncio.CancelledError):
            await monitor


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.parse_args()
    try:
        asyncio.run(main_async())
    except (BrokenPipeError, KeyboardInterrupt):
        pass
