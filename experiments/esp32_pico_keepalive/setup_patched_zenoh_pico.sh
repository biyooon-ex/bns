#!/bin/sh
# zenohex_pico が使う zenoh-pico（1.10.2）をこのディレクトリに複製し、
# patches/ の修正を当てる。元のチェックアウトは書き換えない。
set -eu
cd "$(dirname "$0")"
SRC="${ZENOHEX_PICO_DIR:-$HOME/git/atomvm/zenohex_pico}/zenoh-pico"
DST=zenoh-pico-patched
if [ -e "$DST" ]; then
  echo "$DST already exists; remove it first to recreate" >&2
  exit 1
fi
git -c advice.detachedHead=false clone -q "$SRC" "$DST"
git -C "$DST" -c advice.detachedHead=false checkout -q "$(git -C "$SRC" rev-parse HEAD)"
for p in patches/*.patch; do
  git -C "$DST" apply "../$p"
  echo "applied $p"
done
