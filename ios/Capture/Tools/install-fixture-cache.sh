#!/bin/bash
# FORK-ONLY. Installs a real local-cache.db (Settings > "Export local database") into a
# simulator's app container, so a review can run against real subjects without a WaniKani login.
#
# The export CONTAINS YOUR API TOKEN: error_log.request_headers stores "Authorization: Token
# token=<uuid>". This script therefore scrubs a COPY first, proves the token is gone from the
# copy's raw bytes, and only then installs it. The original is never modified. Never commit,
# attach or share a raw export; a scrubbed one is safe to keep but still holds your study data.
#
# usage: install-fixture-cache.sh <exported-local-cache.db> [simulator-udid|booted] [bundle-id]
#        (launch the app once first, so its data container exists)
set -euo pipefail

SRC="${1:?usage: $0 <exported-local-cache.db> [simulator-udid|booted] [bundle-id]}"
SIM="${2:-booted}"
BID="${3:-com.comebacktomorrow.wanikani}"
[ -f "$SRC" ] || { echo "no such file: $SRC" >&2; exit 1; }

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
SCRUBBED="$WORK/local-cache.db"

python3 - "$SRC" "$SCRUBBED" <<'PY'
import re, shutil, sqlite3, sys
src, dst = sys.argv[1], sys.argv[2]
# Open read-only: the original must never be touched.
con = sqlite3.connect("file:" + src + "?mode=ro", uri=True)
version = con.execute("pragma user_version").fetchone()[0]
tokens = set()
try:
    for (h,) in con.execute("select request_headers from error_log where request_headers is not null"):
        tokens.update(re.findall(r"token=([0-9a-fA-F-]{36})", str(h)))
except sqlite3.OperationalError:
    pass  # no error_log table: nothing to scrub
con.close()

shutil.copyfile(src, dst)
c = sqlite3.connect(dst)
try:
    c.execute("DELETE FROM error_log")
    c.commit()
except sqlite3.OperationalError:
    pass
c.execute("VACUUM")
c.close()

raw = open(dst, "rb").read()
leaks = [t for t in tokens if t.encode() in raw or t.lower().encode() in raw]
uuids = re.findall(rb"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}", raw)
if leaks or uuids or b"Token token=" in raw:
    sys.exit("REFUSING TO INSTALL: the scrubbed copy still contains token-like text")
print(f"scrubbed: schema v{version}, {len(tokens)} token(s) removed, none left in the file's bytes")
PY

CONTAINER="$(xcrun simctl get_app_container "$SIM" "$BID" data 2>/dev/null)" ||
  { echo "app $BID has no data container on $SIM: launch it once first" >&2; exit 1; }
xcrun simctl terminate "$SIM" "$BID" >/dev/null 2>&1 || true
rm -f "$CONTAINER/Documents/local-cache.db" "$CONTAINER/Documents/local-cache.db-wal" \
  "$CONTAINER/Documents/local-cache.db-shm"
cp "$SCRUBBED" "$CONTAINER/Documents/local-cache.db"
echo "installed into $CONTAINER/Documents/local-cache.db"
