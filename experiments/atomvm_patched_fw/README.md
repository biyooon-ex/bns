# atomvm_patched_fw

zenohex_pico v0.1.0-alpha.5 のリリースと同じ組み合わせの AtomVM のファームウェアを、
受信の時間切れを足した zenoh-pico でビルドし直すためのディレクトリです。
AtomVM + zenohex_pico でも keep-alive の問題が直るかを確かめます（設計メモ 2.3 の
「10 回目」）。

原因と修正は [esp32_pico_keepalive](../esp32_pico_keepalive/) の 8・9 回目で
わかったもので、修正は
[../esp32_pico_keepalive/patches/tcp_esp32_rcvtimeo.patch](../esp32_pico_keepalive/patches/tcp_esp32_rcvtimeo.patch)
です。

## 組み合わせ

| もの | 版 | 出どころ |
| --- | --- | --- |
| AtomVM | v0.7.0-beta.0 | GitHub（zenohex_pico alpha.5 の FOR_DEVELOPERS.md の指定） |
| zenohex_pico の C の部分 | v0.1.0-alpha.5 | GitHub |
| zenoh-pico | 1.10.2（6a881c21）＋修正（`ZP_PATCHES`） | `~/git/atomvm/zenohex_pico/zenoh-pico` を複製して修正を当てる |
| パーティション | factory 2 MB | zenohex_pico の issue #15 と同じ（[partitions.patch](partitions.patch)） |
| sdkconfig | `LWIP_IPV6=y`、`ESP_MAIN_TASK_STACK_SIZE=8192` | FOR_DEVELOPERS.md と同じ |

書き込むのは、alpha.5 のリリースの中身（ブートローダー、パーティション表、
`esp32boot.avm`）の `atomvm-esp32.bin` だけを差し替えたものです。ビルドした
`atomvm-esp32.bin` の大きさはリリースのものとほぼ同じでした（1,838,656 バイトと
1,837,888 バイト）。

`~/git/atomvm/` の下の各チェックアウトは書き換えません。複製（`AtomVM/`、
`zenohex_pico/`）とビルドの成果物（`firmware/`、`build.log`）は git に入れません。

**結果（2026-12-09、10 回目）**: 直った。セッションは 263 秒以上一度も切れず、
その間に get を 5 回した（修正前は get のたびに 10 秒後に切れていた）。詳しくは
設計メモ 2.3 の「10 回目」。

`setup.sh` は `../esp32_pico_keepalive/patches/` の修正のうち、環境変数
`ZP_PATCHES` に挙げたものを当てます。既定は `pr1361_espidf_tcp_timeouts uuid_standard_format`
で、upstream に入る予定の形（zenoh-pico の PR #1361 の差分と、PR #1272 と同じ UUID の
修正）です。どちらも ESP32 単体で確かめてあります（設計メモ 2.3 の 11・12 回目）。

10 回目にビルドしたときは、受信の時間切れの修正（`tcp_esp32_rcvtimeo`）だけでした。
その組で作り直すときは次のようにします。

```sh
ZP_PATCHES=tcp_esp32_rcvtimeo ./setup.sh
```

## 作り方

```sh
cd ~/git/bns/experiments/atomvm_patched_fw
./setup.sh                                   # 最初の 1 回だけ。複製を作る
source ~/.espressif/tools/activate_idf_v5.5.5.sh
./build.sh > build.log 2>&1                  # firmware/ ができる
```

## 書き込みと確認

1. ファームウェアを書き込む（tio などはシリアルを閉じておく）。

   ```sh
   cd ~/git/bns/experiments/atomvm_patched_fw/firmware
   python -m esptool --chip esp32s3 -p /dev/cu.usbmodem2101 -b 460800 --before default_reset --after hard_reset write_flash "@flash_args"
   ```

2. zenohd と見張りを、esp32_zid_check の 6 回目と同じく動かす。

   ```sh
   cd ~/git/bns/experiments/esp32_zid_check
   RUST_LOG=zenoh=debug zenohd -c zenohd_bns_check.json5 2>&1 | tee zenohd_patched.log
   ```

   ```sh
   cd ~/git/bns/experiments/esp32_zid_check
   ./watch_sessions.sh
   ```

3. esp32_zid_check の「get しないモード」を書き込み、シリアルを見ながら 3〜4 分
   置く（get が 3 回ほど入る）。

   ```sh
   cd ~/git/bns/experiments/esp32_zid_check
   mix flash_idle
   tio /dev/cu.usbmodem2101
   ```

6 回目（修正前）は、get のたびにちょうど 10 秒後に lease 切れになっていました。
直っていれば `watch_sessions.sh` は `present` のまま変わりません。

## 元に戻す

alpha.5 のリリースをそのまま書き込みます（[esp32_pico_keepalive の README](../esp32_pico_keepalive/README.md)
の「AtomVM に戻す」）。
