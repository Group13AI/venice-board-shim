#!/bin/sh
# Local read-only pair audit. Usage: sh read.sh A|B <url> [depth]
# PASS means both records match a local key and agree, not sender identity.
# VL2_AUDIT_KEY_FILE: existing private directional key, never a master key.
# Use an absolute path to a private file outside the checkout. No key derivation.
# A paired record needs two JSON payloads. A single empty ping cannot be a parent.
# A normal walk audits the original epoch. No payload execution or publishing.
# To verify both sides of the first boundary from explicit read-back URLs:
# sh read.sh --marker A|B ROUND_JS LAST_SPENT PRIOR_URL MARKER_URL
# sh read.sh --transition A|B ROUND_JS LAST_SPENT PRIOR_URL MARKER_URL FIRST_URL
# For a walk across the verified boundary, append HEAD [depth] to --transition.
# --marker alone checks only the retiring pair and never certifies a switch.
# The transition profile requires o="ok" on the REA, and whole-second UTC
# timestamps on both pairs. A disclosed shared key cannot establish authorship.
# LAST_SPENT is the custodian's pre-marker high-water mark for that direction.
# Supply the old directional key as above, the new one via VL2_NEXT_KEY_FILE.
# Review the prior URL and both read-back URLs independently of the public note.
# Use epoch.sh from the same trusted checkout. This is a read-only audit.
# It never spends rounds, changes a ledger or moves a head.
# VL2_AUDIT_HISTORY: optional local .jsonl file. No bodies or raw URLs.
# Requires curl and awk, plus Python 3.9+ to grade HTTP 200 responses.
usage() {
  echo 'usage: read.sh A|B <url> [depth]' >&2
  echo '   or: read.sh --marker A|B ROUND_JS LAST_SPENT PRIOR_URL MARKER_URL' >&2
  echo '   or: read.sh --transition A|B ROUND_JS LAST_SPENT PRIOR_URL MARKER_URL FIRST_URL [HEAD [depth]]' >&2
  exit 2
}
allowed() {
  LC_ALL=C VL2_START="$1" awk 'BEGIN {
    u = ENVIRON["VL2_START"]
    exit !(u ~ /^https:\/\/paste\.rs\/[A-Za-z0-9_-]+$/ ||
           u ~ /^https:\/\/dpaste\.com\/[A-Za-z0-9_-]+(\.txt)?\/?$/)
  }'
}
mode=walk
case "${1:-}" in
  --marker|--transition)
    if [ "$1" = --marker ]; then
      [ "$#" -eq 6 ] || usage
      mode=marker
    else
      [ "$#" -ge 7 ] && [ "$#" -le 9 ] || usage
      mode=transition
    fi
    D=$2; config=$3; spent=$4; anchor_url=$5; H=$6; initial=${7:-}; head=${8:-}
    case "$D" in A|B) ;; *) usage;; esac
    case "$spent" in *[!0-9]*|'') usage;; esac
    [ "${#spent}" -le 10 ] && [ "$spent" -le 4294967291 ] || usage
    if [ "$D" = A ] && [ "$spent" -lt 23 ]; then
      echo "STOP previously spent A rounds" >&2
      exit 1
    fi
    for link in "$anchor_url" "$H" "${7-$H}" "${8-$H}"; do
      allowed "$link" || { echo "STOP unauthorized boundary URL" >&2; exit 4; }
    done
    if [ "$anchor_url" = "$H" ] || [ "$initial" = "$H" ] || [ "$anchor_url" = "$initial" ]; then
      echo "STOP boundary cycle" >&2
      exit 1
    fi
    case "$0" in */*) here=${0%/*};; *) here=.;; esac
    sh "$here/epoch.sh" --from "$config" >/dev/null || exit 1
    MAX=${9:-50}
    ;;
  A|B)
    [ "$#" -ge 2 ] && [ "$#" -le 3 ] && [ -n "$2" ] || usage
    D=$1; H=$2; MAX=${3:-50}
    # Only the explicit transport diagnostic may use a non-default port.
    if [ "$H" != 'https://paste.rs:9/x' ] && ! allowed "$H"; then
      echo "STOP unauthorized starting URL" >&2
      exit 4
    fi
    ;;
  *) usage;;
esac
scratch=$(mktemp -d) || { echo "FAIL cannot create response directory" >&2; exit 1; }
response=$scratch/body
headers=$scratch/headers
trap 'rm -f -- "$response" "$headers" "$scratch/next" "$scratch/seen" "$scratch/marker" "$scratch/first" "$scratch/boundary"; rmdir -- "$scratch"' 0
trap 'exit 1' HUP INT TERM

# GRD 44 classifies a 503 by its final Server header alone. Ignore headers
# from a proxy CONNECT, interim responses and trailers in curl's dump.
final_server_is_envoy() {
  LC_ALL=C awk '
    /^HTTP\// { headers = 1; envoy = 0; next }
    /^[[:space:]]*$/ { headers = 0; next }
    headers && tolower($0) ~ /^server:[[:space:]]*envoy[[:space:]]*$/ { envoy = 1 }
    END { exit !envoy }
  ' "$headers"
}

case "$MAX" in
  *[!0-9]*|'') echo "invalid depth" >&2; exit 2 ;;
esac
[ "$MAX" -gt 0 ] 2>/dev/null || { echo "invalid depth" >&2; exit 2; }
n=0
U=$H
while [ -n "$U" ]; do
  n=$((n+1))
  # During a subsequent walk, use the exact two verified responses rather
  # than fetching either URL twice and risking a different second response.
  if [ "$mode" = across ] && [ "$U" = "$initial" ]; then
    cp -- "$scratch/first" "$response" || exit 1
  elif [ "$mode" = across ] && [ "$U" = "$H" ]; then
    cp -- "$scratch/marker" "$response" || exit 1
  else
    # Keep HTTP errors separate from transport errors. Only parse a complete 200.
    status=$(curl -q -sS -g --max-filesize 65536 --proto '=https' --connect-timeout 10 --max-time 30 \
      -D "$headers" -o "$response" -w '%{http_code}' -- "$U") || {
      rc=$?
      echo "FAIL $n transport (curl $rc)" >&2
      exit 6
    }
    case "$status" in
      200) ;;
      404) echo "FAIL $n not found (HTTP 404)" >&2; exit 5 ;;
      000|'') echo "FAIL $n transport (no HTTP response)" >&2; exit 6 ;;
      410) echo "FAIL $n gone (HTTP 410)" >&2; exit 8 ;;
      503)
        if final_server_is_envoy; then
          echo "FAIL $n transport (HTTP 503, Server: envoy)" >&2
          exit 6
        fi
        echo "FAIL $n HTTP 503" >&2
        exit 7 ;;
      *) echo "FAIL $n HTTP $status" >&2; exit 7 ;;
    esac
  fi
  # Local verification only. Never execute a payload or print its contents.
  command -v python3 >/dev/null 2>&1 || {
    echo "UNVERIFIED n=$n (Python 3 required)" >&2
    exit 2
  }
  # Both addresses were supplied by the custodian. Never use a payload URL
  # to choose which candidate to read. Check the two keys in one process.
  if [ "$mode" = transition ] && [ "$n" -eq 1 ]; then
    mv -- "$response" "$scratch/marker" || exit 1
    U=$initial
    continue
  fi
  if [ "$mode" = walk ]; then
    set --
  else
    set -- "$mode" "$spent" "$anchor_url" "$H" "$initial"
  fi
  python3 -I -B - "$0" "$scratch" "$D" "$n" "$MAX" "$U" "$@" <<'PY'
import datetime, hashlib, hmac, json, os, re, stat, sys
from pathlib import Path

script, scratch, direction, pos, limit, url, *boundary = sys.argv[1:]
base, tmp = Path(script).resolve(), Path(scratch)
n, limit = int(pos), int(limit)
raw = (tmp / 'body').read_bytes()
sha = lambda b: hashlib.sha256(b).hexdigest()
node = sha(url.encode('utf-8'))
digest = sha(raw)
seen = tmp / 'seen'
round_no = None

def read_key(name):
    path = os.environ.get(name)
    if not path or not os.path.isabs(path):
        raise ValueError
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, 'rb') as handle:
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode) or st.st_uid != os.geteuid() or st.st_mode & 0o077 or st.st_nlink != 1:
            raise ValueError
        data = handle.read(129)
        if len(data) > 128:
            raise ValueError
    candidate = data.strip()
    if not re.fullmatch(rb'[0-9a-fA-F]{64}', candidate):
        raise ValueError
    return bytes.fromhex(candidate.decode('ascii'))

def receipt(verdict, reason, code):
    # Optional private history is evidence only. Never trust an old PASS.
    path = os.environ.get('VL2_AUDIT_HISTORY')
    if not path:
        return ''
    import fcntl
    if not path.endswith('.jsonl') or Path(path).resolve() == base:
        raise ValueError
    for name in ("VL2_AUDIT_KEY_FILE", "VL2_NEXT_KEY_FILE"):
        if os.environ.get(name) and Path(path).resolve() == Path(os.environ[name]).resolve():
            raise ValueError
    row = dict(schema='pair-review-1', utc=datetime.datetime.now(datetime.timezone.utc).isoformat(timespec='microseconds'),
               reader=sha(base.read_bytes()), direction=direction, position=n,
               url_hash=node, sha256=digest, size=len(raw), frame_round=round_no,
               verdict=verdict, reason=reason, stop_code=code)
    flags = os.O_RDWR | os.O_CREAT | os.O_APPEND | os.O_NOFOLLOW | os.O_NONBLOCK
    fd = os.open(path, flags, 0o600)
    with os.fdopen(fd, 'r+b') as f:
        info = os.fstat(fd)
        if (not stat.S_ISREG(info.st_mode) or info.st_uid != os.geteuid()
                or info.st_nlink != 1 or info.st_mode & 0o077):
            raise ValueError
        # Serialize short concurrent writes, but never wait on a stalled logger.
        import time
        for attempt in range(6):
            try:
                fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                break
            except BlockingIOError:
                if attempt == 5:
                    raise
                time.sleep(0.01)
        size = os.fstat(fd).st_size
        if size:
            first_row = json.loads(f.readline(4096))
            if not isinstance(first_row, dict) or first_row.get('schema') != 'pair-review-1':
                raise ValueError
            f.seek(-1, 2)
            if f.read(1) != b'\n':
                raise ValueError
        start = max(0, size - 262144)
        f.seek(start)
        change = 'no-recent-match' if start else 'first-seen'
        for line in reversed(f.read().splitlines()):
            try:
                prior = json.loads(line)
            except (ValueError, RecursionError):
                continue
            if (isinstance(prior, dict) and prior.get('url_hash') == node
                    and prior.get('direction') == direction):
                change = 'unchanged' if prior.get('sha256') == digest else 'changed'
                break
        row['comparison'] = change
        f.seek(0, 2)
        f.write(json.dumps(row, separators=(',', ':')).encode('ascii') + b'\n')
    return ' bytes=' + change

def safe_receipt(verdict, reason, code):
    try:
        return receipt(verdict, reason, code)
    except (OSError, ValueError, ImportError, AttributeError, RecursionError, RuntimeError):
        print('WARNING private history unavailable', file=sys.stderr)
        return ''

def finish(verdict, reason, code=1):
    history = safe_receipt(verdict, reason, code)
    label = 'r?' if round_no is None else 'r' + str(round_no)
    print(f'{verdict} {label} n={n} {reason}{history}'.rstrip())
    raise SystemExit(0 if code is None else code)

def decode_frame(value, key):
    if len(value) % 2 or not 32 <= len(value) <= 512:
        finish('VOID', 'invalid wire length')
    b = bytes.fromhex(value.decode('ascii'))
    if b[0] != 2 or b[3] > 240 or len(b) != 16 + b[3]:
        finish('VOID', 'invalid version or length')
    magic = hmac.digest(key, b'VL2-MAGIC'+b[4:8], 'sha256')[:2]
    tag = hmac.digest(key, b'VL2-TAG'+b[:-8], 'sha256')[:8]
    magic_ok = hmac.compare_digest(b[1:3], magic)
    tag_ok = hmac.compare_digest(b[-8:], tag)
    if not (magic_ok and tag_ok):
        finish('VOID','authentication failed')
    return int.from_bytes(b[4:8], 'big'), b[8:-8]

def unique(pairs):
    obj = dict(pairs)
    if len(obj) != len(pairs):
        raise ValueError
    return obj

def reject(_):
    raise ValueError

def verify_pair(key_name, expected_src):
    global round_no
    lines = (raw[:-1] if raw.endswith(b'\n') else raw).split(b'\n')
    records = {}
    for line in lines:
        match = re.fullmatch(rb'(FRAME|END) ([a-fA-F0-9]+)', line)
        if not match or match[1] in records:
            finish('VOID', 'invalid or duplicate record')
        records[match[1]] = match[2]
    if b'FRAME' not in records:
        finish('VOID', 'missing FRAME')
    try:
        key = read_key(key_name)
    except (ValueError, OSError):
        if b'END' not in records:
            finish('VOID', 'missing END')
        finish('UNVERIFIED', 'private directional key unavailable', 2)
    round_no, first = decode_frame(records[b'FRAME'], key)
    if b'END' not in records:
        finish('VOID', 'missing END')
    last, second = decode_frame(records[b'END'], key)
    # Only an authenticated pair can be a FAULT.
    if last != round_no + 1:
        finish('FAULT', 'round discontinuity')
    try:
        pair = [json.loads(p.decode('utf-8'), object_pairs_hook=unique, parse_constant=reject)
                for p in (first, second)]
    except (ValueError, RecursionError):
        finish('FAULT', 'invalid or ambiguous JSON')
    if not all(isinstance(x,dict) for x in pair):
        finish('FAULT', 'invalid payload type')
    if any(x.get('s') != ('VENICE' if direction == 'A' else 'BE6') for x in pair):
        finish('FAULT', 'seat mismatch')
    if not all(isinstance(x.get('prev'),str) for x in pair):
        finish('FAULT', 'missing or invalid prev')
    parent = pair[0]['prev']
    if parent != pair[1]['prev']:
        finish('FAULT', 'prev mismatch')
    if pair[0].get('src') != pair[1].get('src'):
        finish('FAULT', 'source mismatch')
    if pair[0].get('src') != expected_src:
        finish('FAULT', 'missing or unexpected epoch source' if boundary else 'missing or unexpected held source')
    if parent and not re.fullmatch(r'https://(?:paste\.rs/[A-Za-z0-9_-]+|dpaste\.com/[A-Za-z0-9_-]+(?:\.txt)?/?)', parent):
        finish('STOP', 'unauthorized parent', 4)
    tags = tuple(sha(bytes.fromhex(records[label][-16:].decode('ascii'))) for label in (b'FRAME', b'END'))
    if tags[0] == tags[1]:
        finish('FAULT', 'tag replay within node')
    return pair, parent, last, tags, key

def stamp(record):
    value = record.get('ts')
    if not isinstance(value, str) or not re.fullmatch(r'[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z', value):
        finish('FAULT', 'missing or invalid boundary timestamp')
    try:
        return datetime.datetime.strptime(value, '%Y-%m-%dT%H:%M:%SZ')
    except ValueError:
        finish('FAULT', 'invalid boundary calendar date')

OLD = 'drand/6731938'
NEW = 'drand/6732182'
mode = 'walk'
if boundary:
    mode, spent, prior_url, marker_url, first_url = boundary
if mode in ('marker', 'transition'):
    new_bytes, new_url = raw, url
    if mode == 'transition':
        raw, n = (tmp / 'marker').read_bytes(), 1
    digest, node = sha(raw), sha(marker_url.encode('ascii'))
    pair, parent, last, tags, old_key = verify_pair('VL2_AUDIT_KEY_FILE', OLD)
    marker = pair[1]
    if round_no != int(spent) + 1 or parent != prior_url:
        finish('FAULT', 'marker does not extend supplied ledger and head')
    if pair[0].get('t') == 'REA' or marker.get('t') != 'REA' or marker.get('n') != NEW:
        finish('FAULT', 'expected REA in old END naming new source')
    first_round = marker.get('r')
    if type(first_round) is not int or not last < first_round < 0xffffffff:
        finish('FAULT', 'missing or invalid REA first round')
    if marker.get('o') != 'ok':
        finish('FAULT', 'REA outcome must be ok')
    marked_at = stamp(marker)
    if not datetime.datetime(2026, 12, 17, 3, 36) <= stamp(pair[0]) <= marked_at:
        finish('FAULT', 'out-of-order marker or pre-anchor END')
    if marked_at > datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None):
        finish('FAULT', 'future REA timestamp')
    if mode == 'marker':
        finish('PASS', f'old REA r{last} names r{first_round}, marker only', 0)
    # Cache only nonsecret round numbers. Never store a key on disk here.
    (tmp / 'boundary').write_text(f'{round_no} {first_round}\n', encoding='ascii')
    history = safe_receipt('VERIFIED', 'retiring pair only', None)
    print(f'VERIFIED old REA r{last}, checking first new pair{history}')
    raw, n, round_no = new_bytes, 2, None
    digest, node = sha(raw), sha(new_url.encode('ascii'))
    pair, parent, last, first_tags, new_key = verify_pair('VL2_NEXT_KEY_FILE', NEW)
    if hmac.compare_digest(old_key, new_key):
        finish('FAULT', 'transition reused directional key')
    if set(tags).intersection(first_tags):
        finish('FAULT', 'tag replay across epochs')
    if parent != marker_url or round_no != first_round:
        finish('FAULT', 'first new pair does not match REA and marker URL')
    if any(p.get('t') == 'REA' for p in pair):
        finish('FAULT', 'unexpected second transition')
    if not marked_at <= stamp(pair[0]) <= stamp(pair[1]) <= datetime.datetime.now(datetime.timezone.utc).replace(tzinfo=None):
        finish('FAULT', 'out-of-order new pair')
    history = safe_receipt('PASS', 'transition verified', 0)
    print(f'PASS transition {OLD} to {NEW}, first r{round_no}, END r{last}{history}')
    sys.exit(0)

prior = seen.read_text('ascii').splitlines() if seen.exists() else []
visited = {x.split()[0] for x in prior}
at_marker = False
if mode == 'across' and sha(marker_url.encode('ascii')) not in visited:
    old_round, first_round = map(int, (tmp / 'boundary').read_text('ascii').split())
    if url == marker_url:
        if not prior or prior[-1].split()[0] != sha(first_url.encode('ascii')):
            finish('FAULT', 'walk bypassed first new pair')
        pair, parent, last, tags, _ = verify_pair('VL2_AUDIT_KEY_FILE', OLD)
        if round_no != old_round or parent != prior_url:
            finish('FAULT', 'changed marker')
        at_marker = True
    else:
        pair, parent, last, tags, _ = verify_pair('VL2_NEXT_KEY_FILE', NEW)
        if url == first_url:
            if round_no != first_round or parent != marker_url:
                finish('FAULT', 'first new pair changed')
        elif round_no <= first_round + 1 or not parent or parent in (marker_url, prior_url):
            finish('FAULT', 'walk bypassed verified boundary')
else:
    pair, parent, last, tags, _ = verify_pair('VL2_AUDIT_KEY_FILE', OLD)
if not at_marker and any(p.get('t') == 'REA' for p in pair):
    finish('UNVERIFIED', 'unexpected marker, verify its transition separately', 2)
if prior and last >= int(prior[-1].split()[1]):
    finish('FAULT', 'overlap or round regression')
if {tag for row in prior for tag in row.split()[2:]}.intersection(tags):
    finish('FAULT', 'repeated tag in walk')
visited.add(node)
if parent and sha(parent.encode('ascii')) in visited:
    finish('FAULT', 'cycle')
if parent and n >= limit:
    finish('PASS', 'pair verified, walk incomplete at depth limit', 3)
with seen.open('a',encoding='ascii') as f:
    f.write(f'{node} {round_no} {tags[0]} {tags[1]}\n')
(tmp / 'next').write_text(parent+'\n', encoding='ascii')
finish('PASS', 'pair verified', 0 if not parent else None)
PY
  rc=$?
  if [ "$rc" -ne 0 ]; then
    echo "--- nodes $n stopped, exit $rc"
    exit "$rc"
  fi
  [ "$mode" != marker ] || exit 0
  if [ "$mode" = transition ]; then
    [ -n "$head" ] || exit 0
    mv -- "$response" "$scratch/first" || exit 1
    U=$head
    n=0
    mode=across
    continue
  fi
  IFS= read -r U < "$scratch/next" || exit 1
done
echo "--- nodes $n origin reached"
