"""Integrity of the archived decoder. Its expired VEX is never used for scans."""
import datetime
import hashlib
import json
import re
import subprocess


def require(condition, message):
    if not condition:
        raise ValueError(message)


def validate_archive(vex, evidence, identity, root, runtime_hashes, *, historical=True):
    require(vex['approval']['status'] == 'approved', 'Decoder VEX not approved')
    require(evidence['status'] == 'approved', 'Decoder evidence not approved')
    require(identity['Id'] == evidence['image'] == vex['artifact_binding']['image'], 'Decoder image changed')
    require(identity['Architecture'] == evidence['architecture'], 'Decoder architecture changed')
    for name, expected in evidence['repository_sha256'].items():
        source = root / name
        if historical and name in ('Dockerfile.media-validator', 'scripts/media_sandbox.py', 'scripts/media_coordinator.py'):
            source = root / 'docs/security/decoder-89432cb3' / (source.name + '.txt')
        require(hashlib.sha256(source.read_bytes()).hexdigest() == expected, f'Decoder source changed: {name}')
    require(runtime_hashes == evidence['runtime_sha256'], 'Decoder runtime changed')


def validate_binding(vex, evidence, identity, root, runtime_hashes, today=None, *, historical=False):
    validate_archive(vex, evidence, identity, root, runtime_hashes, historical=historical)
    today = today or datetime.datetime.now(datetime.timezone.utc).date()
    require(today <= datetime.date.fromisoformat(evidence['review_due']), 'Decoder evidence expired')
    require(vex['statements'], 'Empty decoder VEX')
    for statement in vex['statements']:
        require(today <= datetime.date.fromisoformat(statement['review_due']), 'Decoder VEX expired')


def verify_release(root, image):
    """A clean scan never authorizes activation or renews expired operator evidence."""
    require(re.fullmatch(r"sha256:[a-f0-9]{64}", image), "immutable_decoder_required")
    directory = root / 'docs/security'
    evidence = json.loads((directory / 'decoder-evidence.approved.json').read_text())
    require(image == evidence['image'], 'Decoder release has no approval for this image')
    today = datetime.datetime.now(datetime.timezone.utc).date()
    require(today <= datetime.date.fromisoformat(evidence['review_due']), 'Decoder evidence expired')
    identity = json.loads(subprocess.check_output(['docker', 'image', 'inspect', image], timeout=10))[0]
    vex = json.loads((directory / 'vex-decoder.approved.json').read_text())
    require(identity['Id'] == image, 'Decoder image changed')
    validate_binding(vex, evidence, identity, root, runtime_hashes(identity, evidence))


def verify_archive(root, identity):
    directory = root / 'docs/security'
    vex = json.loads((directory / 'vex-decoder.approved.json').read_text())
    evidence = json.loads((directory / 'decoder-evidence.approved.json').read_text())
    require(identity['Id'] == evidence['image'], 'Only the archived decoder may use this mode')
    validate_archive(vex, evidence, identity, root, runtime_hashes(identity, evidence))


def runtime_hashes(identity, evidence):
    # Read exact image files in an offline, unprivileged, readonly container.
    code = ('import hashlib,json,pathlib; paths=' + repr(list(evidence['runtime_sha256'])) +
            '; print(json.dumps({p:hashlib.sha256(pathlib.Path(p).read_bytes()).hexdigest() for p in paths}))')
    return json.loads(subprocess.check_output([
        'docker', 'run', '--rm', '--network', 'none', '--read-only',
        '--user', '65532:65532', '--cap-drop', 'ALL', '--security-opt',
        'no-new-privileges', '--pids-limit', '32', '--memory', '256m',
        '--memory-swap', '256m', '--cpus', '1', '--entrypoint', 'python3',
        identity['Id'], '-I', '-c', code], text=True, timeout=30))
