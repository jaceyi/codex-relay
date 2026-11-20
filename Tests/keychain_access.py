"""Opt-in macOS regression check using disposable Keychain items and a built Relay.app."""
import json
from pathlib import Path
import secrets
import shutil
import subprocess
import sys
import tempfile
import uuid

app = Path(sys.argv[1]).resolve() / "Contents"
helper = app / "Helpers/RelayKeychain"
cli = app / "MacOS/RelaySwitch"


def invoke(args, data=None):
    return subprocess.run(args, input=data, capture_output=True, timeout=10)


def check_item(creator, same_identity):
    account = str(uuid.uuid4()).upper()
    value = secrets.token_urlsafe(32)
    body = json.dumps({"key": value, "label": "临时凭据访问测试"}).encode()
    assert invoke([creator, "put", account], body).returncode == 0
    try:
        assert invoke([helper, "exists", account]).returncode == 0
        result = invoke([helper, "read", account])
        if same_identity:
            assert result.returncode == 0 and result.stdout == value.encode()
            assert invoke([cli, "--credential", account]).stdout.rstrip(b"\n") == value.encode()
        else:
            assert result.returncode != 0 and result.stdout == b""
            assert result.stderr.strip() in (b"-25308", b"-25293", b"-25315")
    finally:
        assert invoke([creator, "remove", account]).returncode == 0


with tempfile.TemporaryDirectory() as directory:
    old = Path(directory) / "RelayKeychain"
    shutil.copy2(helper, old)
    check_item(old, same_identity=True)
    subprocess.run(["codesign", "--force", "--sign", "-", "--timestamp=none", "--identifier",
                    "studio.relayswitch.fixture.legacy", str(old)], check=True)
    check_item(old, same_identity=False)
print("PASS — authorized reads, metadata-only lookup and silent denial after an identity change")
