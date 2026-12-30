#!/bin/sh
set -eu
cd "$(dirname "$0")"
src=${1:-../android/app/src/main/assets}
for file in dongguan.json redgreen.jsonl mobilerf.bin; do
    test -s "$src/$file" || { echo "Missing $src/$file" >&2; exit 1; }
done
mkdir -p Shared
for file in dongguan.json redgreen.jsonl mobilerf.bin; do
    cp "$src/$file" Shared/
    cmp "$src/$file" "Shared/$file"
done

# Both independent app checkouts build offline from identical sources.
decoder=$(dirname "$src")/../../../Decoder
if [ -f "$decoder/decoder_bridge.c" ]; then
    mkdir -p Decoder
    rsync -a --exclude=/build/ "$decoder/" Decoder/
    diff -qr -x build "$decoder" Decoder
fi
