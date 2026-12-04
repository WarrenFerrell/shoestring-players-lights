"""Shared deployment and workspace configuration for QLC+ 4."""

import argparse
import base64
import hashlib
import ipaddress
import json
from pathlib import Path
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import uuid
from xml.dom import minidom
from xml.sax.saxutils import escape

NS = "http://www.qlcplus.org/Workspace"


def universe(document):
    root = document.documentElement
    if root.localName != "Workspace" or root.namespaceURI != NS:
        raise ValueError("Expected a QLC+ 4 Workspace XML file.")
    matches = [n for n in document.getElementsByTagNameNS(NS, "Universe")
               if n.parentNode.localName == "InputOutputMap" and n.getAttribute("ID") == "0"]
    if len(matches) != 1:
        raise ValueError("Expected exactly one Universe 1 (XML ID 0).")
    return matches[0]


def children(node, name):
    return [n for n in node.childNodes if n.nodeType == n.ELEMENT_NODE and n.localName == name]


def configure(source, pi_source, mode, interface):
    """Return configured workspace bytes without changing either source."""
    doc, pi_doc = minidom.parseString(source), minidom.parseString(pi_source)
    target, pi_universe = universe(doc), universe(pi_doc)
    outputs = children(pi_universe, "Output")
    if len(outputs) != 1 or outputs[0].getAttribute("Plugin") != "DMX USB":
        raise ValueError("Pi's saved Universe 1 must have exactly one DMX USB output. Save its working configuration first.")
    for node in children(target, "Input") + children(target, "Output"):
        target.removeChild(node)
    target.setAttribute("Passthrough", "True" if mode == "development" else "False")
    if mode == "development":
        ip = ipaddress.IPv4Address(interface)
        if ip.is_loopback or ip.is_unspecified or ip.is_multicast:
            raise ValueError("Art-Net needs the Pi's LAN/Wi-Fi IPv4 address.")
        node = doc.createElementNS(NS, "Input")
        for key, value in {"Plugin": "ArtNet", "UID": str(ip), "Line": "0", "Profile": "None"}.items():
            node.setAttribute(key, value)
        target.appendChild(node)
    target.appendChild(doc.importNode(outputs[0], deep=True))
    # minidom emits literal attribute newlines, which XML reload normalizes to
    # spaces. Preserve numeric references in embedded JavaScript/CSS captions.
    def serialize(node):
        if node.nodeType == node.DOCUMENT_NODE:
            return '<?xml version="1.0" encoding="UTF-8"?>' + ''.join(serialize(n) for n in node.childNodes)
        if node.nodeType != node.ELEMENT_NODE:
            return node.toxml()
        attributes = []
        for name, value in node.attributes.items():
            value = escape(value, {'"': '&quot;', '\n': '&#10;', '\r': '&#13;', '\t': '&#9;'})
            attributes.append(' ' + name + '="' + value + '"')
        start = '<' + node.tagName + ''.join(attributes)
        if not node.childNodes:
            return start + '/>'
        return start + '>' + ''.join(serialize(n) for n in node.childNodes) + '</' + node.tagName + '>'
    result = serialize(doc).encode('UTF-8')
    minidom.parseString(result)
    return result


# Runs on the Pi via SSH. No packages beyond Python 3 and systemd are needed.
REMOTE = r'''
import base64, fcntl, hashlib, json, os, pathlib, re, shutil, subprocess, sys, time
from xml.dom import minidom
p = json.loads(base64.b64decode(sys.argv[1]))
path = pathlib.Path(p['path'])
service = p['service']
ctl = ['systemctl'] + (['--user'] if p['user_service'] else [])
change = ctl if p['user_service'] else ['sudo', '-n'] + ctl
def call(args):
    return subprocess.check_output(args, text=True).strip()
def check():
    if call(ctl + ['show', service, '--property=LoadState', '--value']) != 'loaded':
        raise RuntimeError('Service not found: ' + service)
    start = call(ctl + ['show', service, '--property=ExecStart', '--value'])
    # Refuse to replace a workspace that the service will not load.
    pattern = r'(?:^|\s)(?:-o|--open)(?:=|\s+)[\x22\x27]?' + re.escape(str(path)) + r'(?=[\x22\x27\s;}]|$)'
    if not re.search(pattern, start):
        raise RuntimeError('Service ExecStart must explicitly load this absolute workspace path with -o/--open. Actual ExecStart: ' + start)
    if path.is_symlink() or not path.is_file():
        raise RuntimeError('Workspace must be an existing regular file, not a symlink: ' + str(path))
    if path.stat().st_uid != os.getuid() or not os.access(path.parent, os.W_OK):
        raise RuntimeError('SSH user must own the workspace and be able to write its directory.')
check()
if p['action'] == 'inspect':
    data = path.read_bytes()
    conn = os.environ.get('SSH_CONNECTION', '').split()
    print(json.dumps({'workspace': base64.b64encode(data).decode(),
                      'sha256': hashlib.sha256(data).hexdigest(),
                      'interface': conn[2] if len(conn) == 4 else ''}))
else:
    stage = pathlib.Path(p['stage'])
    # All deployers using these scripts share this lock.
    with open(str(path) + '.deploy.lock', 'a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        if hashlib.sha256(path.read_bytes()).hexdigest() != p['previous_sha256']:
            raise RuntimeError('Pi workspace changed since preflight; nothing installed. Run deployment again.')
        data = stage.read_bytes()
        if hashlib.sha256(data).hexdigest() != p['new_sha256']:
            raise RuntimeError('Uploaded file checksum mismatch; nothing installed.')
        minidom.parseString(data)
        backup = pathlib.Path(str(path) + '.bak-' + p['token'])
        shutil.copy2(path, backup)
        print('Backup: ' + str(backup), flush=True)
        # Stop before swapping so an exiting process cannot overwrite the new file.
        subprocess.run(change + ['stop', service], check=True)
        try:
            shutil.copymode(path, stage)
            os.replace(stage, path)
            subprocess.run(change + ['restart', service], check=True)
            time.sleep(3)
            subprocess.run(ctl + ['is-active', '--quiet', service], check=True)
        except BaseException:
            subprocess.run(change + ['stop', service], check=False)
            restore = pathlib.Path(str(stage) + '.restore')
            shutil.copy2(backup, restore)
            os.replace(restore, path)
            subprocess.run(change + ['restart', service], check=True)
            print('Deployment failed. Restored the previous workspace and restarted the service.', file=sys.stderr)
            raise
        print('Workspace installed; service is active. Check the lights in QLC+.')
'''


def remote(target, params, capture=False):
    encoded = base64.b64encode(json.dumps(params).encode()).decode()
    command = 'python3 -c ' + shlex.quote(REMOTE) + ' ' + shlex.quote(encoded)
    return subprocess.run(['ssh', target, command], check=True, capture_output=capture, text=True)


def main(mode):
    parser = argparse.ArgumentParser(description=f'Deploy QLC+ in {mode} mode. Original laptop file is never modified.')
    parser.add_argument('workspace', type=Path)
    parser.add_argument('--target', default='lights@shoestring.local')
    parser.add_argument('--service', default='qlcplus.service')
    parser.add_argument('--user-service', action='store_true', help='Use systemctl --user instead of sudo systemctl')
    parser.add_argument('--remote-workspace', default='/home/lights/Aladdin.qxw', help='Absolute .qxw path loaded by service ExecStart')
    parser.add_argument('--artnet-interface', help="Development only: Pi IPv4 address; defaults to the SSH connection's server address")
    parser.add_argument('--prepare-only', action='store_true', help='Create configured file, but do not upload or restart')
    parser.add_argument('--pi-workspace', type=Path, help='Offline --prepare-only: use this saved Pi workspace instead of SSH')
    parser.add_argument('--output', type=Path, help='Optional local copy of the configured workspace')
    args = parser.parse_args()
    if not re.fullmatch(r'[A-Za-z0-9_.-]+@[A-Za-z0-9][A-Za-z0-9_.-]*', args.target):
        parser.error('--target must be user@hostname or user@IPv4')
    if not re.fullmatch(r'[A-Za-z0-9_@.-]+', args.service) or args.service.startswith('-'):
        parser.error('Invalid service name')
    if not re.fullmatch(r'/[A-Za-z0-9_./-]+\.qxw', args.remote_workspace) or '..' in args.remote_workspace.split('/'):
        parser.error('--remote-workspace must be an absolute .qxw path without spaces or special characters')
    if args.pi_workspace and not args.prepare_only:
        parser.error('--pi-workspace is only for offline --prepare-only')
    if args.prepare_only and not args.output:
        parser.error('--prepare-only requires --output')
    if args.output:
        for source_path in (args.workspace, args.pi_workspace):
            if source_path is not None and (
                args.output.resolve() == source_path.resolve()
                or (args.output.exists() and source_path.exists() and args.output.samefile(source_path))
            ):
                parser.error('--output must not overwrite either source workspace')
    source = args.workspace.read_bytes()
    universe(minidom.parseString(source))
    params = {'path': args.remote_workspace, 'service': args.service, 'user_service': args.user_service}
    if args.pi_workspace:
        info = {'workspace': base64.b64encode(args.pi_workspace.read_bytes()).decode(), 'interface': ''}
    else:
        for tool in ('ssh', 'scp'):
            if not shutil.which(tool):
                raise RuntimeError('Install OpenSSH; missing command: ' + tool)
        print('Checking Pi service and reading its saved USB mapping...', flush=True)
        info = json.loads(remote(args.target, dict(params, action='inspect'), capture=True).stdout)
    interface = args.artnet_interface or info['interface']
    if mode == 'development' and not interface:
        parser.error('Provide --artnet-interface with the Pi IPv4 address')
    configured = configure(source, base64.b64decode(info['workspace']), mode, interface)
    if args.output:
        args.output.write_bytes(configured)
        print('Configured copy: ' + str(args.output))
    if args.prepare_only:
        print('Prepared only; nothing uploaded or restarted.')
        return
    token = uuid.uuid4().hex
    parent = args.remote_workspace.rsplit('/', 1)[0]
    stage = parent + '/.qlc-deploy-' + token + '.qxw'
    try:
        with tempfile.TemporaryDirectory(prefix='qlc-deploy-') as temporary:
            upload = Path(temporary) / 'workspace.qxw'
            upload.write_bytes(configured)
            print('Uploading ' + mode + ' workspace...', flush=True)
            subprocess.run(['scp', str(upload), args.target + ':' + stage], check=True)
        remote(args.target, dict(params, action='install', stage=stage, token=token,
               previous_sha256=info['sha256'], new_sha256=hashlib.sha256(configured).hexdigest()))
        if mode == 'development':
            print('Laptop: Universe 1 Art-Net output -> ' + interface + ', Art-Net universe 0. Keep Pi cues stopped when testing.')
    finally:
        # Only this invocation's staging file; never delete the backup or active workspace.
        subprocess.run(['ssh', args.target, 'rm -f -- ' + shlex.quote(stage)], check=False)


def run(mode):
    try:
        main(mode)
    except (Exception, KeyboardInterrupt) as exc:
        if isinstance(exc, subprocess.CalledProcessError) and exc.stderr:
            print(exc.stderr, file=sys.stderr)
        print('Deployment failed: ' + str(exc), file=sys.stderr)
        sys.exit(1)
