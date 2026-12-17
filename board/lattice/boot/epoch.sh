#!/bin/sh
# Validate VL2 configuration as data. Never execute JavaScript or activate an epoch.
# sh epoch.sh [--from local-round.js] [outfile]
# sh epoch.sh --audit-legacy --from local-round.js
# A match establishes neither sender identity nor a verified transition.
command -v python3 >/dev/null 2>&1 || { echo "epoch: Python 3 required" >&2; exit 2; }
exec python3 -I -B - "$@" <<'PY'
import argparse
import hashlib
import os
from pathlib import Path
import re
import stat
import subprocess
import sys
import tempfile
import time

LIMIT = 4096
PUBLIC_CONFIG = "https://cdn.jsdelivr.net/gh/Group13AI/venice-board-shim@main/board/lattice/boot/round.js"
# SHA-256 of the four unquoted ASCII values in this order, each followed by LF.
ORDER = ("EPOCH", "ANCHOR", "SALT", "SALT_SRC")
PIN = "26711fab72256ea87e9310db98786464b79bbe51da0d81b0b4e581786673c020"
# Local evidence only. Pin the complete historical file, including its old aliases.
LEGACY_FILE = "c1d06b3349bedfc8a818c5ec98f3f66d3465b2d026d4b7f29e7927c3c0fe354a"
PATTERNS = {
    "EPOCH": r'[1-9][0-9]{0,18}',
    "ANCHOR": r'"[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z"',
    "SALT": r'"[0-9a-f]{64}"',
    "SALT_SRC": r'"drand/[1-9][0-9]{0,18}"',
}

def acquire(source):
    if source is not None:
        with os.fdopen(os.open(source, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), "rb") as handle:
            if not stat.S_ISREG(os.fstat(handle.fileno()).st_mode):
                raise ValueError("expected a regular input file")
            return handle.read(LIMIT + 1)
    # Only this public, moving config is fetched. Never follow redirects.
    cmd = ["curl", "-q", "-s", "--proto", "=https", "--max-filesize", str(LIMIT),
           "--connect-timeout", "8", "--max-time", "20", "-w", "%{http_code}",
           "--", PUBLIC_CONFIG + "?x=" + str(time.time_ns())]
    result = subprocess.run(cmd, stdout=subprocess.PIPE, timeout=25)
    if result.returncode or result.stdout[-3:] != b"200":
        raise ValueError("configuration fetch failed")
    return result.stdout[:-3]

def parse(data):
    if not 0 < len(data) <= LIMIT:
        raise ValueError("empty or oversized configuration")
    text = data.decode("ascii")
    if "\r" in text:
        if "\n" in text.replace("\r\n", ""):
            raise ValueError("mixed line endings")
        text = text.replace("\r\n", "\n")
    lines = text.removesuffix("\n").split("\n")
    if len(lines) != len(ORDER):
        raise ValueError("expected four declarations")
    fields = {}
    for line in lines:
        match = re.fullmatch(r'[ \t]*window\.([A-Z_]+)[ \t]*=[ \t]*("[^"]*"|[0-9]+)[ \t]*;[ \t]*', line)
        if not match:
            raise ValueError("unsupported or incomplete declaration")
        field, value = match.groups()
        if field in fields:
            raise ValueError("duplicate declaration")
        if field not in PATTERNS or not re.fullmatch(PATTERNS[field], value):
            raise ValueError("unknown declaration or invalid value")
        fields[field] = value
    values = "".join(fields[name].strip('"') + "\n" for name in ORDER).encode("ascii")
    if hashlib.sha256(values).hexdigest() != PIN:
        raise ValueError("configuration differs from the reviewed epoch tuple")
    return "".join(f"window.{name}={fields[name]};\n" for name in ORDER).encode("ascii")

def write_snapshot(path, data):
    # A snapshot may only create a new private file or reuse identical bytes.
    # Never overwrite a configuration, alias, symlink, ledger or unrelated file.
    with tempfile.TemporaryDirectory(dir=path.parent) as folder:
        temp = Path(folder) / "snapshot"
        with temp.open("xb") as handle:
            os.fchmod(handle.fileno(), 0o600)
            handle.write(data)
            handle.flush()
            os.fsync(handle.fileno())
        try:
            os.link(temp, path)
        except FileExistsError:
            fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
            with os.fdopen(fd, "rb") as current:
                info = os.fstat(fd)
                if (not stat.S_ISREG(info.st_mode) or info.st_uid != os.geteuid()
                        or info.st_mode & 0o077 or info.st_nlink != 1
                        or current.read(len(data) + 1) != data):
                    raise ValueError("destination already exists and is unsafe or different")

cli = argparse.ArgumentParser(prog="epoch.sh", description="Validate the pinned VL2 tuple only", allow_abbrev=False)
cli.add_argument("--from", dest="sources", type=Path, action="append", metavar="ROUND_FILE")
cli.add_argument("--audit-legacy", action="store_true", help="compare the exact old local file without exporting it")
cli.add_argument("outfile", type=Path, nargs="?")
args = cli.parse_args()
if args.sources and len(args.sources) != 1:
    cli.error("only one --from is allowed")
if args.audit_legacy and (not args.sources or args.outfile is not None):
    cli.error("--audit-legacy requires --from and forbids output files")
try:
    data = acquire(args.sources[0] if args.sources else None)
    if args.audit_legacy:
        if hashlib.sha256(data).hexdigest() != LEGACY_FILE:
            raise ValueError("unrecognized historical file")
        print("PASS legacy file audit only. No activation.")
    else:
        canonical = parse(data)
        if args.outfile is not None:
            write_snapshot(args.outfile, canonical)
        print("PASS pinned configuration only. Transition evidence still required.")
except UnicodeError:
    sys.exit("epoch: expected ASCII")
except ValueError as exc:
    sys.exit(f"epoch: {exc}")
except (OSError, subprocess.SubprocessError):
    sys.exit("epoch: unable to read configuration or save snapshot")
PY
