#!/bin/sh
# FORK-ONLY. Names this build's sink host (FORK_SINK_HOST) in the built Info.plist: the one host the
# app may reach with a certificate of its own. Xcode puts build settings into a plist's values but
# not its keys, and this one is a key, so ios/Info.plist holds a placeholder. Fails if the host
# isn't there afterwards: the app would build and then refuse to reach its sink.
#   set-sink-host.sh <Info.plist> <host>
set -eu
PLIST=$1
HOST=${2:-}
fail() { echo "error: sink host: $*" >&2; exit 1; }
case "$HOST" in
  ""|*[!A-Za-z0-9.-]*) fail "FORK_SINK_HOST is '$HOST', which is not a host name" ;;
esac
DOMAINS=NSAppTransportSecurity.NSExceptionDomains
KEY=$DOMAINS.$(printf '%s' "$HOST" | sed 's/\./\\./g')
PLACEHOLDER="$DOMAINS.\$(FORK_SINK_HOST)"
if rule=$(plutil -extract "$PLACEHOLDER" xml1 -o - "$PLIST" 2>/dev/null); then
  plutil -remove "$PLACEHOLDER" "$PLIST"
  plutil -insert "$KEY" -xml "$rule" "$PLIST"
fi
plutil -extract "$KEY" xml1 -o /dev/null "$PLIST" >/dev/null 2>&1 || fail "$HOST is not in $PLIST"
echo "Sink host: $HOST"
