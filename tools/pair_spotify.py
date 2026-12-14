#!/usr/bin/env python3
"""Prepare private local pairing; optionally register and apply via Spicetify (--apply)."""
from pathlib import Path
from datetime import datetime, timezone
import argparse
import configparser
import importlib.util
import json
import os
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('music_bridge', ROOT/'backend/music_bridge.py')
bridge = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bridge)


def atomic(path, value, mode):
    if path.is_symlink():
        raise ValueError('Symlink destination refused')
    fd, name = tempfile.mkstemp(prefix='.daemon-music-', dir=path.parent)
    try:
        with os.fdopen(fd,'wb') as f:
            f.write(value); f.flush(); os.fsync(f.fileno())
        os.chmod(name,mode); os.replace(name,path)
    finally:
        Path(name).unlink(missing_ok=True)


def prepare(state, spicetify):
    key = bridge.private_key(state, initialize=True)
    if spicetify.is_symlink() or (spicetify/'Extensions').is_symlink():
        raise ValueError('Symlink extension directory refused')
    extensions = spicetify/'Extensions'
    extensions.mkdir(parents=True,exist_ok=True)
    backup = state/('pairing-backup-'+datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%S%fZ'))
    backup.mkdir(mode=0o700)
    content = {
        'daemon-music.js':(ROOT/'spicetify/daemon-music.js').read_bytes(),
        'daemon-music-session.js':('globalThis.__DaemonMusicSession='+json.dumps({'base':'http://127.0.0.1:8975','key':key})+';\n').encode()
    }
    for name,data in content.items():
        target = extensions/name
        if target.is_symlink():raise ValueError('Symlink extension refused')
        if target.exists():
            shutil.copyfile(target,backup/name); (backup/name).chmod(0o600)
        atomic(target,data,0o600 if name.endswith('session.js') else 0o644)
    return backup


def apply_spicetify(spicetify):
    """Register extensions in Spicetify config and apply without restarting Spotify."""
    cfg_path = spicetify / 'config-xpui.ini'
    cfg = configparser.ConfigParser(interpolation=None)
    if cfg_path.exists():
        cfg.read(cfg_path)
    spotify_path = Path(cfg.get('Setting', 'spotify_path', fallback='/opt/spotify/'))
    backup_ver = cfg.get('Backup', 'version', fallback='').strip()

    subprocess.run(['spicetify', 'config', 'extensions', 'daemon-music-session.js', 'daemon-music.js'], check=True)
    cmd = ['spicetify']
    if not backup_ver or not (spicetify / 'Backup').is_dir():
        cmd.append('backup')
    cmd.extend(['apply', '--no-restart'])
    subprocess.run(cmd, check=True)

    installed_session = spotify_path / 'Apps/xpui/extensions/daemon-music-session.js'
    if installed_session.exists() and not installed_session.is_symlink():
        os.chmod(installed_session, 0o600)


if __name__ == '__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--state-dir',type=Path,default=Path.home()/'.local/state/daemon-music')
    parser.add_argument('--spicetify-dir',type=Path,default=Path.home()/'.config/spicetify')
    parser.add_argument('--apply',action='store_true',help='Register extensions and run spicetify [backup] apply --no-restart')
    args=parser.parse_args()
    saved=prepare(args.state_dir,args.spicetify_dir)
    print('Prepared public extension + private local bootstrap. Existing files backed up at '+str(saved))
    print('Exclude pairing.key, daemon-music-session.js and pairing backups from sync/publication.')
    if args.apply:
        apply_spicetify(args.spicetify_dir)
        print('Applied Spicetify extensions without restarting Spotify.')
    else:
        print('Then run: spicetify config extensions daemon-music-session.js daemon-music.js')
        print('Apply with the official Spicetify CLI when ready; preserve private bootstrap permissions in generated assets.')
