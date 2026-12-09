# zenoh-pico を AtomVM なしで ESP32-S3（M5Stack CoreS3）に載せ、セッションを
# 開いたまま何も通信せずに置いて、keep-alive が送られるかを確かめる。
# zenoh-pico は、CoreS3 の AtomVM と同じもの（zenohex_pico の zxp_avm_esp32 の
# コンポーネント経由で、zenohex_pico/zenoh-pico の 1.10.2）を使う。
cmake_minimum_required(VERSION 3.16)

set(ZENOHEX_PICO_DIR "$ENV{HOME}/git/atomvm/zenohex_pico"
    CACHE PATH "zenohex_pico のチェックアウト")
set(EXTRA_COMPONENT_DIRS "${ZENOHEX_PICO_DIR}/zxp_avm_esp32/zenoh_pico_component")

include($ENV{IDF_PATH}/tools/cmake/project.cmake)
project(pico_keepalive)
