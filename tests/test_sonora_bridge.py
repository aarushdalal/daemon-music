import asyncio
import importlib.util
import json
from pathlib import Path
import unittest
from unittest.mock import AsyncMock

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('sonora_bridge', ROOT / 'backend/sonora_bridge.py')
sb = importlib.util.module_from_spec(spec)
spec.loader.exec_module(sb)


class SonoraValidationTests(unittest.TestCase):
    def test_validate_request_allowlist(self):
        self.assertEqual(sb.validate_request({'id': '1', 'op': 'queue', 'args': {}})[1], 'queue')
        self.assertEqual(
            sb.validate_request({'id': '2', 'op': 'search', 'args': {'query': 'daft punk', 'kind': 'song', 'limit': 10}})[2]['query'],
            'daft punk',
        )
        self.assertEqual(
            sb.validate_request({'id': '3', 'op': 'play_link', 'args': {'link': 'https://open.spotify.com/track/123'}})[1],
            'play_link',
        )
        self.assertEqual(
            sb.validate_request({'id': '4', 'op': 'switch_provider', 'args': {'slug': 'tidal'}})[2]['slug'],
            'tidal',
        )

        bad_requests = [
            [],
            {'id': '1', 'op': 'exec'},
            {'id': '1', 'op': 'search', 'args': {'query': '   '}},
            {'id': '1', 'op': 'search', 'args': {'query': 'ok', 'kind': 'podcast'}},
            {'id': '1', 'op': 'search', 'args': {'query': 'ok', 'limit': 99}},
            {'id': '1', 'op': 'play_link', 'args': {'link': 'file:///etc/passwd'}},
            {'id': '1', 'op': 'play_link', 'args': {'link': 'https://example.com/x\nrm'}},
            {'id': '1', 'op': 'switch_provider', 'args': {'slug': 'bad slug!'}},
            {'id': '1', 'op': 'queue', 'args': {'extra': 1}},
        ]
        for req in bad_requests:
            with self.assertRaises(ValueError):
                sb.validate_request(req)

    def test_normalization_bounds_and_sanitization(self):
        queue = sb.normalize_queue({
            'previous': [{'track': {'title': '<img src=x>', 'artists': ['A'], 'album': 'B', 'duration': 120}, 'kind': 'context'}],
            'current': {'track': {'title': 'Now', 'artists': ['B'], 'album': 'C', 'duration': 200}, 'kind': 'context'},
            'upcoming': [{'track': {'title': 'x' * 400, 'artists': ['C'], 'album': 'D', 'duration': 90}, 'kind': 'queued'}] * 120,
            'truncated': True,
        })
        self.assertEqual(len(queue['upcoming']), 100)
        self.assertEqual(len(queue['upcoming'][0]['title']), 256)
        self.assertEqual(queue['previous'][0]['title'], '<img src=x>')
        self.assertTrue(queue['truncated'])

        hits = sb.normalize_search([
            {'kind': 'song', 'title': 'One More Time', 'by': 'Daft Punk', 'duration': 320, 'link': 'https://open.spotify.com/track/1'},
            {'kind': 'song', 'title': 'Bad', 'by': 'X', 'link': 'javascript:alert(1)'},
        ])
        self.assertEqual(len(hits), 1)
        self.assertEqual(hits[0]['title'], 'One More Time')

        lyrics = sb.normalize_lyrics({
            'state': 'ready',
            'source': 'lrclib',
            'synced': True,
            'current': {'start_ms': 1000, 'text': 'Line 1', 'romanized': None},
            'lines': [{'start_ms': i * 1000, 'text': f'Line {i}'} for i in range(600)],
        })
        self.assertEqual(len(lyrics['lines']), 500)
        self.assertEqual(lyrics['current']['text'], 'Line 1')


class SonoraBridgeAsyncTests(unittest.IsolatedAsyncioTestCase):
    async def test_rpc_queue_and_search(self):
        events = []
        bridge = sb.SonoraBridge('/usr/bin/sonora', emit=events.append)

        async def fake_exec(*args, timeout=12.0):
            if args[:2] == ('--json', 'queue'):
                return json.dumps({
                    'previous': [],
                    'current': {'track': {'title': 'Track 1', 'artists': ['Artist'], 'album': 'Album', 'duration': 180}, 'kind': 'context'},
                    'upcoming': [],
                    'truncated': False,
                })
            if args[:2] == ('--json', 'search'):
                return json.dumps([
                    {'kind': 'song', 'title': 'Found', 'by': 'Artist', 'duration': 200, 'link': 'https://tidal.com/track/1'}
                ])
            if args[:2] == ('--json', 'current'):
                return 'null'
            if args[:2] == ('--json', 'providers'):
                return json.dumps([{'slug': 'spotify', 'stored': True, 'current': True}])
            return ''

        bridge.exec_cli = AsyncMock(side_effect=fake_exec)
        res_q = await bridge.rpc({'id': 'q1', 'op': 'queue', 'args': {}})
        self.assertTrue(res_q['ok'])
        self.assertEqual(res_q['result']['current']['title'], 'Track 1')

        res_s = await bridge.rpc({'id': 's1', 'op': 'search', 'args': {'query': 'Found', 'kind': 'song', 'limit': 10}})
        self.assertTrue(res_s['ok'])
        self.assertEqual(res_s['result'][0]['link'], 'https://tidal.com/track/1')

        res_sw = await bridge.rpc({'id': 'p1', 'op': 'switch_provider', 'args': {'slug': 'spotify'}})
        self.assertTrue(res_sw['ok'])
        self.assertEqual(res_sw['result']['provider'], 'spotify')


if __name__ == '__main__':
    unittest.main()
