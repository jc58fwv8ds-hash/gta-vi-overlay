#!/bin/zsh
# Copies the canonical data files in data/ (reading-terms.json, slang.json,
# fewshot.json, reading-rules.txt, ocr-fixes.json)
# to the app's Application Support folder, which is where the app reads them.
# The repository copy is the source of truth (supervisor note 0138); the
# previous Application Support copy is kept as *.bak-<timestamp>.
# The raw OCR corpus is never part of data/ and is not touched here.
set -e
repo=${0:A:h:h}
dest="$HOME/Library/Application Support/GTAOverlay"
mkdir -p "$dest"
stamp=$(date +%Y%m%d-%H%M%S)
for name in reading-terms.json slang.json fewshot.json reading-rules.txt ocr-fixes.json; do
  src="$repo/data/$name"
  case $name in
    *.json) python3 -c "import json,sys; json.load(open(sys.argv[1]))" "$src" ;;   # must be valid JSON
  esac
  if [ -f "$dest/$name" ] && ! cmp -s "$src" "$dest/$name"; then
    cp "$dest/$name" "$dest/$name.bak-$stamp"
  fi
  cp "$src" "$dest/$name"
  echo "synced $name"
done
