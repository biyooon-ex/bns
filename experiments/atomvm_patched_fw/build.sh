#!/bin/bash
# setup.sh で作った複製から AtomVM の ESP32-S3 のファームウェアをビルドし、
# zenohex_pico v0.1.0-alpha.5 のリリースの中身の atomvm-esp32.bin だけを
# 差し替えたものを firmware/ に作る。
set -eu
cd "$(dirname "$0")"
HERE=$(pwd)
RELEASE="${RELEASE:-$HOME/git/atomvm/AtomVM-img/zxp-alpha5/zenohex_pico_atomvm_esp32s3_artifact_zenoh-pico-1.10.2-6a881c21}"
COMPONENTS="$HERE/zenohex_pico/zxp_avm_esp32/zenoh_pico_component;$HERE/zenohex_pico/zxp_avm_esp32/zenohex_pico_component"

# ESP-IDF の有効化のスクリプトはスクリプトの中からは読み込めないので、先に
#   source ~/.espressif/tools/activate_idf_v5.5.5.sh
# を実行しておく。
if [ -z "${IDF_PATH:-}" ] || [ -z "${IDF_PYTHON_ENV_PATH:-}" ]; then
  echo "ESP-IDF is not active: run 'source ~/.espressif/tools/activate_idf_v5.5.5.sh' first" >&2
  exit 1
fi
# idf.py は有効化のスクリプトのシェル関数なので、このスクリプトからは直接呼ぶ
idf() { "$IDF_PYTHON_ENV_PATH/bin/python" "$IDF_PATH/tools/idf.py" "$@"; }
cd AtomVM/src/platforms/esp32

if [ ! -f sdkconfig ]; then
  idf set-target esp32s3
fi
# zenohex_pico の FOR_DEVELOPERS.md の menuconfig の設定と同じ
sed -i '' \
  -e 's/^# CONFIG_LWIP_IPV6 is not set$/CONFIG_LWIP_IPV6=y/' \
  -e 's/^CONFIG_LWIP_IPV6=n$/CONFIG_LWIP_IPV6=y/' \
  -e 's/^CONFIG_ESP_MAIN_TASK_STACK_SIZE=.*/CONFIG_ESP_MAIN_TASK_STACK_SIZE=8192/' \
  sdkconfig

idf -DEXTRA_COMPONENT_DIRS="$COMPONENTS" build

grep -E '^CONFIG_LWIP_IPV6=|^CONFIG_ESP_MAIN_TASK_STACK_SIZE=' sdkconfig

cd "$HERE"
rm -rf firmware
cp -R "$RELEASE" firmware
cp AtomVM/src/platforms/esp32/build/atomvm-esp32.bin firmware/atomvm-esp32.bin
echo "firmware/ ready (release files + patched atomvm-esp32.bin)"
