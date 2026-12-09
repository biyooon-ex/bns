#!/bin/sh
# zenohex_pico v0.1.0-alpha.5 のリリースと同じ組み合わせ（AtomVM v0.7.0-beta.0、
# zenoh-pico 1.10.2）の AtomVM のファームウェアを、受信の時間切れを足した
# zenoh-pico でビルドするための複製をこのディレクトリに作る。
# 手元の ~/git/atomvm/ の各チェックアウトは書き換えない。
set -eu
cd "$(dirname "$0")"
HERE=$(pwd)
PATCHES="$HERE/../esp32_pico_keepalive/patches"
ZENOH_PICO_SRC="${ZENOH_PICO_SRC:-$HOME/git/atomvm/zenohex_pico/zenoh-pico}"

for d in AtomVM zenohex_pico; do
  if [ -e "$d" ]; then
    echo "$d already exists; remove it first to recreate" >&2
    exit 1
  fi
done

git -c advice.detachedHead=false clone -q --depth 1 --branch v0.7.0-beta.0 \
  https://github.com/atomvm/AtomVM.git AtomVM
git -c advice.detachedHead=false clone -q --depth 1 --branch v0.1.0-alpha.5 \
  https://github.com/biyooon-ex/zenohex_pico.git zenohex_pico

# zenoh_pico_component は ../../zenoh-pico を見るので、そこに直した zenoh-pico を置く
git -c advice.detachedHead=false clone -q "$ZENOH_PICO_SRC" zenohex_pico/zenoh-pico
git -C zenohex_pico/zenoh-pico -c advice.detachedHead=false checkout -q "$(git -C "$ZENOH_PICO_SRC" rev-parse HEAD)"
# 当てる修正（../esp32_pico_keepalive/patches/ の下のファイル名から .patch を除いたもの）。
# tcp_esp32_rcvtimeo と pr1361_espidf_tcp_timeouts は同じ箇所を直すので、どちらか一方。
# 既定は、upstream に入る予定の形（PR #1361 の差分と、PR #1272 と同じ UUID の修正）。
ZP_PATCHES="${ZP_PATCHES:-pr1361_espidf_tcp_timeouts uuid_standard_format}"
for name in $ZP_PATCHES; do
  git -C zenohex_pico/zenoh-pico apply "$PATCHES/$name.patch"
  echo "applied $name"
done

# リリースと同じパーティション（factory 2 MB。zenohex_pico の issue #15）
patch -s -d AtomVM -p1 < "$HERE/partitions.patch"
echo "applied partitions.patch"
