#!/bin/sh
# FORK-ONLY. Checks the two build scripts' rules (bundle-test-plan.sh, bundle-packed-data.sh) in a
# temporary folder. Run it by hand after changing either: scripts/test-build-scripts.sh
set -u
IOS=$(cd "$(dirname "$0")/.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
BAD=0
OWN=com.comebacktomorrow.wanikani
PUBLIC=com.example.tsurukame-capture
EXAMPLE=$IOS/TestPlan/example-test-plan.json

say() { if [ "$1" = ok ]; then echo "ok    $2"; else echo "FAIL  $2"; BAD=1; fi; }
# plan <what> <pass|fail> <local> <id> <plan> <format expected>
plan() {
  rm -f "$TMP/out.json"; echo stale > "$TMP/out.json"
  if FORK_LOCAL_SETTINGS=$3 PRODUCT_BUNDLE_IDENTIFIER=$4 FORK_TEST_PLAN=$5 SRCROOT=$TMP \
    "$IOS/scripts/bundle-test-plan.sh" "$TMP/out.json" >"$TMP/log" 2>&1; then got=pass; else got=fail; fi
  format=$(plutil -extract format raw -o - "$TMP/out.json" 2>/dev/null) || format=
  if [ "$got" = "$2" ] && [ "$format" = "$6" ]; then say ok "$1"; else say bad "$1 ($got, ${format:-nothing written})"; fi
}
plan "no settings: the public app, no tests"            pass NO  $PUBLIC "" no_tests_v1
plan "no settings, Dave's id: refused"                  fail NO  $OWN "" ""
plan "no settings, any other id: refused"               fail NO  com.someone.app "" ""
plan "settings that don't name a plan: refused"         fail YES com.someone.app "" ""
plan "settings that say NONE: no tests"                 pass YES com.someone.app NONE no_tests_v1
plan "Dave's id with NONE: refused"                     fail YES $OWN NONE ""
plan "Dave's id with a plan: the plan"                  pass YES $OWN "$EXAMPLE" test_plan_v1
plan "Dave's id, the plan missing: refused"             fail YES $OWN "$TMP/nowhere.json" ""
sed 's/2030-01-01/2030-02-30/' "$EXAMPLE" > "$TMP/wrong.json"
plan "Dave's id, a plan with a wrong date: refused"     fail YES $OWN "$TMP/wrong.json" ""
printf '{"format": "no_tests_v1"}' > "$TMP/none.json"
plan "a no-tests file passed off as a plan: refused"    fail YES $OWN "$TMP/none.json" ""

RULES=$IOS/Capture/MeaningLabels.swift
VERSION=$(sed -n 's/.*static let version = "\(meaning_labels_v[0-9]*\)".*/\1/p' "$RULES")
database() { # <format> <labels>
  rm -rf "$TMP/src"; mkdir -p "$TMP/src"
  sqlite3 "$TMP/src/meaning-bundle.sqlite" "CREATE TABLE meta(key TEXT, value TEXT);
    INSERT INTO meta VALUES ('format','$1'),('label_version','$2'),('terrain','example');"
}
packed() { # <what> <pass|fail> <file that must be there, or a - and one that must not>
  mkdir -p "$TMP/app"; echo stale > "$TMP/app/stale"
  if "$IOS/scripts/bundle-packed-data.sh" "$TMP/src" "$TMP/app" "$RULES" >"$TMP/log" 2>&1; then got=pass; else got=fail; fi
  case "$3" in
    -*) if [ -e "$TMP/app/${3#-}" ]; then there=bad; else there=ok; fi ;;
    *) if [ -e "$TMP/app/$3" ]; then there=ok; else there=bad; fi ;;
  esac
  if [ "$got" = "$2" ] && [ "$there" = ok ]; then say ok "$1"; else say bad "$1 ($got): $(tail -1 "$TMP/log")"; fi
}
mkdir -p "$TMP/src"
packed "nothing packed: builds, and an old copy goes"   pass -stale
database meaning_bundle_v1 "$VERSION"
packed "good meaning data: copied"                      pass meaning-bundle.sqlite
database meaning_bundle_v0 "$VERSION"
packed "another format: refused"                        fail -meaning-bundle.sqlite
database meaning_bundle_v1 meaning_labels_v1
packed "other label rules: refused"                     fail -meaning-bundle.sqlite
rm -rf "$TMP/src"; mkdir -p "$TMP/src"; echo "not a database" > "$TMP/src/meaning-bundle.sqlite"
packed "not a database: refused"                        fail -meaning-bundle.sqlite
database meaning_bundle_v1 "$VERSION"
sqlite3 "$TMP/src/meaning-bundle.sqlite" "PRAGMA journal_mode = WAL" >/dev/null
packed "a WAL database: refused"                        fail -meaning-bundle.sqlite
model() {
  rm -rf "$TMP/src"; mkdir -p "$TMP/src/bge-small-jmdict/a b"
  echo weights > "$TMP/src/bge-small-jmdict/a b/w.bin"
  sha=$(shasum -a 256 "$TMP/src/bge-small-jmdict/a b/w.bin" | cut -d' ' -f1)
  printf '{"format":"meaning_model_v1","name":"%s","files":[{"path":"%s","size":8,"sha256":"%s"}]}' \
    "$1" "$2" "$sha" > "$TMP/src/bge-small-jmdict/manifest.json"
}
model bge-small-jmdict "a b/w.bin"
packed "a good model: copied"                           pass "bge-small-jmdict/a b/w.bin"
echo changed > "$TMP/src/bge-small-jmdict/a b/w.bin"
packed "a changed model file: refused"                  fail "-bge-small-jmdict/a b/w.bin"
model bge-small-v2 "a b/w.bin"
packed "another model in its place: refused"            fail "-bge-small-jmdict/manifest.json"
model bge-small-jmdict "../w.bin"
packed "a file outside the model: refused"              fail -w.bin
host() { # <what> <pass|fail> <host> <plist>
  if "$IOS/scripts/set-sink-host.sh" "$4" "$3" >"$TMP/log" 2>&1; then got=pass; else got=fail; fi
  if [ "$got" = "$2" ]; then say ok "$1"; else say bad "$1 ($got): $(tail -1 "$TMP/log")"; fi
}
cp "$IOS/Info.plist" "$TMP/Info.plist"
host "no host: refused"                                 fail "" "$TMP/Info.plist"
host "something that is not a host: refused"            fail 'a b"' "$TMP/Info.plist"
host "the host takes the placeholder's place"           pass sink.example.com "$TMP/Info.plist"
host "again, on a plist that has it"                    pass sink.example.com "$TMP/Info.plist"
host "another host's plist: refused"                    fail other.example.com "$TMP/Info.plist"
if grep -q 'FORK_SINK_HOST' "$TMP/Info.plist"; then say bad "a placeholder is left"; else say ok "no placeholder is left"; fi
[ "$BAD" = 0 ] && echo "All as expected"
exit $BAD
