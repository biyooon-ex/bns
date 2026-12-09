#!/bin/sh
# zenohex_pico が使う zenoh-pico（1.10.2）をこのディレクトリに複製し、
# patches/ の修正を当てる。元のチェックアウトは書き換えない。
#
# 使い方:
#   ./setup_patched_zenoh_pico.sh                 # 既定の組（下の DEFAULT_PATCHES）
#   ./setup_patched_zenoh_pico.sh tcp_esp32_rcvtimeo uuid_standard_format   # 9〜11 回目の組
#
# 引数は patches/ の下のファイル名から .patch を除いたもの。
# tcp_esp32_rcvtimeo と pr1361_espidf_tcp_timeouts は同じ箇所を直すので、
# どちらか一方だけを使う。作り直すときは zenoh-pico-patched/ を消してから実行する。
set -eu
cd "$(dirname "$0")"
DEFAULT_PATCHES="pr1361_espidf_tcp_timeouts uuid_standard_format"
SRC="${ZENOHEX_PICO_DIR:-$HOME/git/atomvm/zenohex_pico}/zenoh-pico"
DST=zenoh-pico-patched
if [ -e "$DST" ]; then
  echo "$DST already exists; remove it first to recreate" >&2
  exit 1
fi
if [ $# -eq 0 ]; then
  set -- $DEFAULT_PATCHES
fi
git -c advice.detachedHead=false clone -q "$SRC" "$DST"
git -C "$DST" -c advice.detachedHead=false checkout -q "$(git -C "$SRC" rev-parse HEAD)"
for name in "$@"; do
  git -C "$DST" apply "../patches/$name.patch"
  echo "applied $name"
done
echo "$*" > "$DST/APPLIED_PATCHES"
