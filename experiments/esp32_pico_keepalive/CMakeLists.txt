# zenoh-pico を AtomVM なしで ESP32-S3（M5Stack CoreS3）に載せ、セッションを
# 開いたまま何も通信せずに置いて、keep-alive が送られるかを確かめる。
# zenoh-pico は、CoreS3 の AtomVM と同じもの（zenohex_pico の zxp_avm_esp32 の
# コンポーネント経由で、zenohex_pico/zenoh-pico の 1.10.2）を使う。
cmake_minimum_required(VERSION 3.16)

set(ZENOHEX_PICO_DIR "$ENV{HOME}/git/atomvm/zenohex_pico"
    CACHE PATH "zenohex_pico のチェックアウト")
# ON: patches/ の修正を当てた zenoh-pico のコピー（zenoh-pico-patched/、
#     setup_patched_zenoh_pico.sh で作る）を使う（9 回目）。
# OFF: zenohex_pico のチェックアウトの zenoh-pico をそのまま使う（8 回目まで）。
# 変えたら idf.py fullclean してからビルドする。
option(PATCHED_ZENOH_PICO "修正した zenoh-pico を使う" ON)
if(PATCHED_ZENOH_PICO)
    set(EXTRA_COMPONENT_DIRS "${CMAKE_CURRENT_LIST_DIR}/patched/zenoh_pico_component")
else()
    set(EXTRA_COMPONENT_DIRS "${ZENOHEX_PICO_DIR}/zxp_avm_esp32/zenoh_pico_component")
endif()

# zenoh-pico のログの量（"" / ERROR / WARN / INFO / DEBUG）。zenoh-pico の
# CMakeLists.txt が読む。変えたら idf.py fullclean してからビルドする。
set(ZENOH_LOG "DEBUG" CACHE STRING "zenoh-pico のログの量" FORCE)

include($ENV{IDF_PATH}/tools/cmake/project.cmake)
project(pico_keepalive)
