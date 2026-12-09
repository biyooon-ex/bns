# esp32_pico_keepalive

zenoh-pico だけで（AtomVM なしで）M5Stack CoreS3 から Zenoh のセッションを開き、
何も通信せずに置いて、keep-alive が送られるかを確かめるための ESP-IDF の
プロジェクトです。

[esp32_zid_check](../esp32_zid_check/) の 3 回目で、AtomVM + zenohex_pico の
ESP32 版は get の合間に keep-alive を送っておらず、ルーターが 10 秒の lease 切れで
セッションを閉じていることがわかりました（設計メモ 2.3 の「3 回目」）。同じ
zenoh-pico 1.10.2 を Mac で動かすと keep-alive は送られていたので、問題は ESP32
でだけ起きています。この実験で、それが zenoh-pico 自体の問題か、AtomVM や
zenohex_pico と組み合わせたときの問題かを切り分けます。

| 結果 | わかること |
| --- | --- |
| このプロジェクトでも 10 秒ほどで lease 切れになる | zenoh-pico の ESP32 向けの部分の問題（eclipse-zenoh/zenoh-pico に報告） |
| このプロジェクトでは切れない | AtomVM や zenohex_pico と組み合わせたときの問題（zenohex_pico に報告） |

**結果（2026-12-09）**: 約 110 秒間通信しなくても切れなかった。問題は AtomVM と
zenohex_pico の組み合わせの側にある（設計メモ 2.3 の「4 回目」）。

## 中身

- zenoh-pico は、CoreS3 の AtomVM に入っているのと同じもの
  （`~/git/atomvm/zenohex_pico/zenoh-pico`、1.10.2）を、zenohex_pico の
  `zxp_avm_esp32/zenoh_pico_component` 経由で使います。
- セッションは zenohex_pico の ESP32 版と同じく `z_open(..., NULL)`（既定の
  オプション）で、client モードで開きます。開いたあとは put も get もせず、
  5 秒ごとに経過時間と空きメモリをシリアルに出すだけです。
- ZID はルーター上で `11111111111111111111111111111111`（1 が 32 個）に見える
  ように与えます（zenoh-pico の UUID の読み違いを打ち消す形）。
- Wi-Fi の SSID とパスワードは、AtomVM が使っている NVS（名前空間 `atomvm`、
  キー `sta_ssid` / `sta_psk`）から読みます。ソースにパスワードを書く必要は
  ありません。NVS は消しません。
- 接続先は [main/main.c](main/main.c) の `ROUTER`（`tcp/192.168.10.110:7447`、
  esp32_zid_check と同じ Mac）です。

## 準備：ESP-IDF の環境

ESP-IDF v5.5.5（EIM で `~/.espressif` に入っているもの。AtomVM のビルドに
使ったもの）を使います。

```sh
source ~/.espressif/tools/activate_idf_v5.5.5.sh
```

ESP-IDF の Python の仮想環境（`~/.espressif/tools/python/v5.5.5/venv`）は
Homebrew の `python@3.14` を使っています。Homebrew から `python@3.14` が消えると
`idf.py` が動かなくなります（2026-12-09 に一度起きたので、`brew install python@3.14`
で入れ直した）。

## ビルドと書き込み

**書き込むと CoreS3 の AtomVM（zenohex_pico 入り）は上書きされます**。
終わったら下の「AtomVM に戻す」で書き戻してください。

```sh
cd experiments/esp32_pico_keepalive
source ~/.espressif/tools/activate_idf_v5.5.5.sh
idf.py set-target esp32s3   # 最初の 1 回だけ
idf.py build
idf.py -p /dev/cu.usbmodem2101 flash
```

シリアルのポートを tio などが開いていると書き込めないので、先に閉じてください。

## 手順

1. Mac で zenohd をログ付きで起動する（esp32_zid_check と同じ設定）。

   ```sh
   cd experiments/esp32_zid_check
   RUST_LOG=zenoh=debug zenohd -c zenohd_bns_check.json5 2>&1 | tee zenohd_keepalive.log
   ```

2. 別の端末で、この実験の ZID を見張る。

   ```sh
   cd experiments/esp32_zid_check
   ./watch_sessions.sh 11111111111111111111111111111111
   ```

3. CoreS3 に書き込み、シリアルを見る（`tio /dev/cu.usbmodem2101 -b 115200`）。
   `session open` が出たら、そのまま **1 分以上** 置く。

4. 結果を見る。
   - `watch_sessions.sh` が `present` のまま変わらなければ、keep-alive は送られて
     います。
   - `absent` になったら、zenohd のログで閉じた理由を確かめます。

     ```sh
     grep -E "expired|Closing transport|New transport opened" zenohd_keepalive.log | grep -v send_request
     ```

     `expired after 10000 milliseconds` なら lease 切れです。

シリアルの出力、`watch_sessions.sh` の出力、上の grep の結果を貼ってください。
タスクウォッチドッグ（`task_wdt`）の表示が出るかどうかも見どころです。

## AtomVM に戻す

zenohex_pico v0.1.0-alpha.3 のリリース ZIP の中身（手元では
`~/git/atomvm/AtomVM-img/zxp-alpha3/zenohex_pico_atomvm_esp32s3_artifact_zenoh-pico-1.10.2-6a881c21/`）
にある README の手順で書き込みます。

```sh
cd ~/git/atomvm/AtomVM-img/zxp-alpha3/zenohex_pico_atomvm_esp32s3_artifact_zenoh-pico-1.10.2-6a881c21
python -m esptool --chip "esp32s3" -b 460800 --before default_reset --after hard_reset write_flash "@flash_args"
```

`esptool` の入った Python で実行してください（上の ESP-IDF の環境を有効にして
いれば `python -m esptool` が使えます）。そのあと、確認したいアプリ
（esp32_zid_check など）を `mix flash` で書き込みます。NVS の Wi-Fi の設定は
消えていないはずです。
