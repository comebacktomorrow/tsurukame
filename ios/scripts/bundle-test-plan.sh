#!/bin/sh
# FORK-ONLY. Puts the running tests' plan into the app, as test-plan.json (Capture/TestPlan.swift
# reads it), or a file that says there are no tests. The build fails when a plan is missing or
# invalid, so a mistake can't quietly end a test.
#   bundle-test-plan.sh <output>              the build phase: goes by the FORK_ build settings
#   bundle-test-plan.sh --check <plan.json>   checks a plan and writes nothing
#
# BuildConfigs/Fork.xcconfig explains the settings. Which one the app gets:
#   no Local.xcconfig            no tests, and only under the public bundle id
#   FORK_TEST_PLAN = NONE        no tests
#   FORK_TEST_PLAN = <a path>    that plan, checked
#   FORK_TEST_PLAN not set       the build fails: no tests is never guessed from something missing
set -eu
fail() { echo "error: test plan: $*" >&2; exit 1; }

PUBLIC_ID=com.example.tsurukame-capture
# The app whose tests are running (Dave's). It is never built without its plan, whatever the
# settings say. Take this out when they have ended.
TESTED_ID=com.comebacktomorrow.wanikani

no_tests() {
  printf '{"format": "no_tests_v1"}\n' > "$OUT"
  echo "Test plan: none, nothing is hidden or locked"
  exit 0
}

if [ "${1:-}" = "--check" ]; then
  OUT=
  PLAN=${2:?a plan to check}
else
  OUT=${1:?where to write it}
  rm -f "$OUT"
  ID=${PRODUCT_BUNDLE_IDENTIFIER:-}
  PLAN=${FORK_TEST_PLAN:-}
  if [ "${FORK_LOCAL_SETTINGS:-NO}" != "YES" ]; then
    [ "$ID" = "$PUBLIC_ID" ] || fail "the bundle id is $ID, but there is no" \
      "BuildConfigs/Local.xcconfig. Copy Local.xcconfig.example to it and fill it in."
    if [ -f "${SRCROOT:-.}/TestPlan/test-plan.json" ]; then
      echo "warning: this checkout has a test plan but no BuildConfigs/Local.xcconfig, so this" \
        "is the public app ($PUBLIC_ID), with no tests"
    fi
    no_tests
  fi
  [ -n "$PLAN" ] || fail "BuildConfigs/Local.xcconfig doesn't set FORK_TEST_PLAN (a path, or NONE)"
  if [ "$PLAN" = "NONE" ]; then
    case "$ID" in
      "$TESTED_ID"|"$TESTED_ID".*) fail "$ID has tests running: FORK_TEST_PLAN can't be NONE" ;;
    esac
    no_tests
  fi
fi

[ -f "$PLAN" ] || fail "no file at $PLAN"
get() { /usr/bin/plutil -extract "$1" raw -o - "$PLAN" 2>/dev/null; }
[ "$(get format)" = "test_plan_v1" ] || fail "not a readable test_plan_v1 file"

day() {
  value=$(get "$1") || fail "$1 is missing"
  # date(1) rolls 2027-02-30 over to March, so the day has to come back as it went in.
  [ "$(/bin/date -j -u -f %Y-%m-%d "$value" +%Y-%m-%d 2>/dev/null)" = "$value" ] ||
    fail "$1 is not a date: $value"
}
for key in shows_from.home_health shows_from.review_boxes shows_from.history_everywhere; do
  day "$key"
done
for name in fallen recovery leeches; do
  day "switches.$name.not_before"
  waits=$(get "switches.$name.waits_for") || fail "switches.$name.waits_for is missing"
  get "tests.$waits.name" >/dev/null || fail "switches.$name waits for no such test: $waits"
done
tests=$(get tests) || fail "tests is missing"
for id in round_7 shaky_climb custody $tests; do
  for key in name about hides locks; do
    get "tests.$id.$key" >/dev/null || fail "tests.$id.$key is missing"
  done
  day "tests.$id.from"
  if get "tests.$id.to" >/dev/null; then day "tests.$id.to"; fi
done
day tests.round_7.to
day tests.shaky_climb.to
cut=$(get tests.shaky_climb.cut) || fail "tests.shaky_climb.cut is missing"
/bin/date -j -u -f %Y-%m-%dT%H:%M:%S "${cut%.*}" +%s >/dev/null 2>&1 ||
  fail "tests.shaky_climb.cut is not an instant: $cut"
case "$(get tests.custody.floor_days)" in
  ''|0|*[!0-9]*) fail "tests.custody.floor_days is not a number of days" ;;
esac
case "$(get leech_threshold_locked)" in
  true|false) ;;
  *) fail "leech_threshold_locked is not true or false" ;;
esac

[ -z "$OUT" ] || cp "$PLAN" "$OUT"
echo "Test plan: valid"
