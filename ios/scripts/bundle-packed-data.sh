#!/bin/sh
# FORK-ONLY. Copies what is in ios/PackedData into the app (PackedData/README.md): the meaning data
# and a small meaning model, so that the app has them with no sink. Neither has to be there. What is
# there has to be right, or the build fails: the app would ignore it without a word.
#   bundle-packed-data.sh <PackedData folder> <output folder> <MeaningLabels.swift>
set -eu
SRC=$1
OUT=$2
RULES=$3
fail() { echo "error: packed data: $*" >&2; exit 1; }

rm -rf "$OUT"

DATA=$SRC/meaning-bundle.sqlite
if [ -f "$DATA" ]; then
  meta() { /usr/bin/sqlite3 -readonly "$DATA" "SELECT value FROM meta WHERE key = '$1'" 2>/dev/null; }
  format=$(meta format) || format=
  [ "$format" = "meaning_bundle_v1" ] ||
    fail "meaning-bundle.sqlite is not a meaning_bundle_v1 file (format: ${format:-none})"
  wanted=$(sed -n 's/.*static let version = "\(meaning_labels_v[0-9]*\)".*/\1/p' "$RULES")
  [ -n "$wanted" ] || fail "can't read this app's label version from $RULES"
  labels=$(meta label_version) || labels=
  [ "$labels" = "$wanted" ] ||
    fail "meaning-bundle.sqlite is for ${labels:-no label rules}; this app needs $wanted"
  # A database in WAL mode can't be opened inside the app, which is read-only.
  case "$(od -An -tu1 -j18 -N2 "$DATA" | tr -d ' ')" in
    11) ;;
    *) fail "meaning-bundle.sqlite is in WAL mode: run PRAGMA journal_mode = DELETE on it" ;;
  esac
  mkdir -p "$OUT"
  cp "$DATA" "$OUT/"
  echo "Packed data: meaning data, terrain $(meta terrain)"
else
  echo "note: packed data: no PackedData/meaning-bundle.sqlite, so the meaning data has to come from a sink"
fi

MODEL=bge-small-jmdict
if [ -d "$SRC/$MODEL" ]; then
  manifest=$SRC/$MODEL/manifest.json
  get() { /usr/bin/plutil -extract "$1" raw -o - "$manifest" 2>/dev/null; }
  [ -f "$manifest" ] || fail "$MODEL has no manifest.json"
  [ "$(get format)" = "meaning_model_v1" ] || fail "$MODEL is not a meaning_model_v1 package"
  [ "$(get name)" = "$MODEL" ] || fail "$MODEL holds another model: $(get name)"
  count=$(get files) || fail "$MODEL lists no files"
  [ "$count" -gt 0 ] || fail "$MODEL lists no files"
  mkdir -p "$OUT/$MODEL"
  cp "$manifest" "$OUT/$MODEL/"
  i=0
  while [ "$i" -lt "$count" ]; do
    path=$(get "files.$i.path")
    case "$path" in /*|*..*) fail "$MODEL lists a file outside itself: $path" ;; esac
    [ -f "$SRC/$MODEL/$path" ] || fail "$MODEL is missing $path"
    [ "$(shasum -a 256 "$SRC/$MODEL/$path" | cut -d' ' -f1)" = "$(get "files.$i.sha256")" ] ||
      fail "$MODEL: $path is not the file its manifest lists"
    mkdir -p "$(dirname "$OUT/$MODEL/$path")"
    cp "$SRC/$MODEL/$path" "$OUT/$MODEL/$path"
    i=$((i + 1))
  done
  echo "Packed data: the model $MODEL"
else
  echo "note: packed data: no PackedData/$MODEL, so no meaning model comes with the app"
fi
