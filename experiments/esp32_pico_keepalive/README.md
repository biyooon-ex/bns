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

その後、AtomVM + zenohex_pico では **get を 1 回呼ぶと、そのセッションの
keep-alive が止まる**ことがわかった（6 回目）。そこで今の版は、esp32_zid_check の
「get しないモード」と同じく、`@/*/router` を 1 回 get してから 60 秒間何もしない、を
繰り返す（`DO_GET` が 1。7 回目）。

| 7 回目の結果 | わかること |
| --- | --- |
| get の 10 秒後に lease 切れになる | zenoh-pico の ESP32 向けの部分の問題 |
| 切れない | zenohex_pico の get の実装の問題 |

**7 回目の結果（2026-12-09）**: 開いた直後の 1 回目の get のちょうど 10 秒後に
lease 切れになった。AtomVM なしでも起きるので、zenoh-pico 側にも原因がある。
ただし zenoh-pico がつなぎ直したあとのセッションでは、2 回目の get のあと約 75 秒
切れなかった（AtomVM ではつなぎ直したあとも毎回切れていた）。詳しくは設計メモ
2.3 の「7 回目」。

今の版（8 回目）は、開いてから 30 秒何もせず（`FIRST_GET_DELAY_MS`）、そのあと
7 回目と同じく get と 60 秒の待ちを繰り返す。zenoh-pico のデバッグログも出す
（[CMakeLists.txt](CMakeLists.txt) の `ZENOH_LOG`）。

| 8 回目の結果 | わかること |
| --- | --- |
| 30 秒は切れず、1 回目の get の 10 秒後に切れる | 開いた直後かどうかに関係なく、最初のセッションでの get が条件 |
| 1 回目の get のあとも切れない | 開いた直後の get が条件 |
| get の前に切れる | get と関係なく、最初のセッションで keep-alive が送られていない（4 回目と食い違う） |

**8 回目の結果（2026-12-09）**: 1 回目の get のあとは切れず、2 回目の get のあと
（約 17 秒後）に切れた。tcpdump から、ESP32 の keep-alive の間隔が設計の約 3.3 秒
ではなく約 7.5 秒で、ルーターの keep-alive を受け取った直後にしか出ていないことが
わかった。原因は zenoh-pico の `tcp_esp32.c` が受信の時間切れを設定しておらず、
read のタスクが executor を止めていること（設計メモ 2.3 の「8 回目」）。

今の版（9 回目）は、その修正を確かめる。zenoh-pico のコピー（`zenoh-pico-patched/`）
に [patches/tcp_esp32_rcvtimeo.patch](patches/tcp_esp32_rcvtimeo.patch)
（`_z_tcp_esp32_open` で `SO_RCVTIMEO` を `tout`、既定 100 ms にする。POSIX 版と
同じ）を当てて使う。いちばん切れやすい「開いた直後の get」から始め、20 秒おきに
get する。

| 9 回目の結果 | わかること |
| --- | --- |
| ESP32 の keep-alive が約 3.3 秒おきに出て、get のあとも切れない | 原因は受信の時間切れが無いこと。この修正で直る |
| 間隔は縮んだが、まだ切れる | 原因はほかにもある |
| 間隔が 7.5 秒のまま | 修正が効いていない（ビルドに使われていないなど） |

**9 回目の結果（2026-12-09）**: 開いた直後の get から 20 秒おきに get しても、
148 秒以上一度も切れなかった。keep-alive は約 3.3〜3.5 秒おきに出るようになり、
get のあとの間隔も約 7 秒で lease の 10 秒に収まった。原因は `tcp_esp32.c` の
受信の時間切れが無いことで、この修正で直る（設計メモ 2.3 の「9 回目」）。

今の版（11 回目）は、UUID の読み違いの修正
（[patches/uuid_standard_format.patch](patches/uuid_standard_format.patch)。
`_z_uuid_to_bytes` の `i == 18` を `i == 20` にする。upstream の PR #1272 と同じ）も
当て、ZID を標準の 8-4-4-4-12 の形（`01234567-89ab-cdef-0123-456789abcdef`）で与える。

| 11 回目にルーターから見える ZID | わかること |
| --- | --- |
| `efcdab8967452301efcdab8967452301` | UUID の修正で、標準の形を正しく読めるようになった |
| `efcdab8967450301efcdab8967452301` | 修正が効いていない（10 バイト目が 0x03 のまま） |

**11 回目の結果（2026-12-09）**: ルーターから `efcdab8967452301efcdab8967452301` に
見えた。UUID の修正で、標準の形を正しく読めるようになった（設計メモ 2.3 の
「11 回目」）。

今の版（12 回目）は、受信の時間切れの修正（`tcp_esp32_rcvtimeo`）の代わりに、upstream の
PR #1361 の差分全体（[patches/pr1361_espidf_tcp_timeouts.patch](patches/pr1361_espidf_tcp_timeouts.patch)。
`SO_RCVTIMEO`、`SO_SNDTIMEO` 1 秒、時間切れ付きの `connect()`、`accept()` 側の時間切れ）
と UUID の修正を当てる。

```sh
rm -rf zenoh-pico-patched
./setup_patched_zenoh_pico.sh pr1361_espidf_tcp_timeouts uuid_standard_format
idf.py fullclean build
```

zenoh-pico のログは INFO にした（DEBUG の大量の表示で、CPU を取られたかどうかが
見えにくくならないように）。シリアルには `z_open` にかかった時間と、5 秒ごとの表示が
100 ms 以上遅れたとき（`LATE by … ms`）を出す。

| 12 回目で見ること | 期待 |
| --- | --- |
| `session open in … ms` | 開ける（`connect()` の時間切れは 100 ms なので、Wi-Fi で間に合うか） |
| 20 秒おきの get のあと | 切れない（9 回目と同じ） |
| 途中で zenohd を起動し直す | zenoh-pico が自分でつなぎ直す。`LATE` がどれだけ出るか（PR #1361 のコメントにある、ルーターの再起動で CPU を使い切る問題） |

**12 回目の結果（2026-12-09）**: `z_open` は 30 ms。get を 12 回しても切れなかった。
zenohd を起動し直すと 0.5 秒後につなぎ直し、`LATE` は一度も出なかった。開いた直後の
「expired after 4ms」は、前の起動の同じ ZID のセッションがルーターに残っていたためで、
PR とは関係ない（設計メモ 2.3 の「12 回目」）。

## 中身

- zenoh-pico は、CoreS3 の AtomVM に入っているのと同じもの
  （`~/git/atomvm/zenohex_pico/zenoh-pico`、1.10.2）を、zenohex_pico の
  `zxp_avm_esp32/zenoh_pico_component` 経由で使います。
- セッションは zenohex_pico の ESP32 版と同じく `z_open(..., NULL)`（既定の
  オプション）で、client モードで開きます。
- [main/main.c](main/main.c) の `DO_GET` で動きを選びます。
  - `1`（今の設定）: `@/*/router` を時間切れ 2 秒で get し、返事の数と大きさを
    出してから、60 秒間 Zenoh の関数を呼ばずに待つ、を繰り返します。get は
    zenohex_pico の ESP32 版と同じく、返事をコールバックで受け、時間切れか返事が
    出そろったところで呼ばれるコールバックで完了を知ります。
  - `0`: 開いたあとは put も get もしません（4 回目）。
- 何もしない間は、5 秒ごとに経過時間と空きメモリをシリアルに出します。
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

## 修正した zenoh-pico のコピーを作る（9 回目から）

[CMakeLists.txt](CMakeLists.txt) の `PATCHED_ZENOH_PICO` が ON（既定）のときは、
このディレクトリの `zenoh-pico-patched/`（git には入れない）を使います。最初に
1 回、次で作ります。`~/git/atomvm/zenohex_pico/zenoh-pico` を手元に複製して
`patches/` の修正を当てるだけで、元のチェックアウトは書き換えません。既定の組は
upstream に入る予定の形（PR #1361 の差分と UUID の修正）です。9〜11 回目の組
（私たちの受信の時間切れの修正と UUID の修正）にするときは、引数で選びます。

```sh
cd ~/git/bns/experiments/esp32_pico_keepalive
rm -rf zenoh-pico-patched
./setup_patched_zenoh_pico.sh                                            # 既定の組
./setup_patched_zenoh_pico.sh tcp_esp32_rcvtimeo uuid_standard_format    # 9〜11 回目の組
```

元の zenoh-pico で動かすときは、`idf.py -DPATCHED_ZENOH_PICO=OFF fullclean build`
のように切り替えます（切り替えたら `fullclean` が要ります）。コンポーネントの
定義は [patched/zenoh_pico_component/CMakeLists.txt](patched/zenoh_pico_component/CMakeLists.txt)
で、zenohex_pico のものと参照先だけが違います。

## ビルドと書き込み

**書き込むと CoreS3 の AtomVM（zenohex_pico 入り）は上書きされます**。
終わったら下の「AtomVM に戻す」で書き戻してください。

```sh
cd ~/git/bns/experiments/esp32_pico_keepalive
source ~/.espressif/tools/activate_idf_v5.5.5.sh
idf.py set-target esp32s3   # 最初の 1 回だけ
idf.py build
idf.py -p /dev/cu.usbmodem2101 flash
```

シリアルのポートを tio などが開いていると書き込めないので、先に閉じてください。

## 手順

1. Mac で zenohd をログ付きで起動する（esp32_zid_check と同じ設定）。

   ```sh
   cd ~/git/bns/experiments/esp32_zid_check
   RUST_LOG=zenoh=debug zenohd -c zenohd_bns_check.json5 2>&1 | tee zenohd_keepalive.log
   ```

2. 別の端末で、この実験の ZID を見張る。

   ```sh
   cd ~/git/bns/experiments/esp32_zid_check
   ./watch_sessions.sh 11111111111111111111111111111111
   ```

3. （8 回目）もう 1 つの端末で、ESP32 と zenohd の間のパケットを記録する。
   keep-alive が ESP32 から送られているのか、送られていないのかがわかる。
   ESP32 の IP アドレスはシリアルの `got ip` の行に出る（前回と同じとは限らない）。
   `en9` は 192.168.10.110 を持つ Mac のインターフェース（2026-12-09 時点。`ifconfig` で確かめる）。

   ```sh
   sudo tcpdump -l -i en9 -n -tttt host <ESP32 の IP> and tcp port 7447 | tee ~/git/bns/experiments/esp32_pico_keepalive/tcpdump_keepalive.txt
   ```

   IP がわかる前に始めたいときは `host <ESP32 の IP> and` を外し、`tcp port 7447`
   だけにする（Mac の他の Zenoh の通信も入る）。

4. CoreS3 に書き込み、シリアルを見る（`tio /dev/cu.usbmodem2101 -b 115200`）。
   `session open` が出たら、そのまま **2〜3 分**置く（`DO_GET` が 1 なら、get を
   2〜3 回はさむ）。

5. 結果を見る。
   - `watch_sessions.sh` が `present` のまま変わらなければ、keep-alive は送られて
     います。`DO_GET` が 1 なら、特に各 get（`get done` の行）の約 10 秒後に
     `absent` にならないかを見ます。
   - `absent` になったら、zenohd のログで閉じた理由を確かめます。

     ```sh
     grep -E "expired|Closing transport|New transport opened" zenohd_keepalive.log | grep -v send_request
     ```

     `expired after 10000 milliseconds` なら lease 切れです。

シリアルの出力（zenoh-pico のデバッグログ込み）、`watch_sessions.sh` の出力、
上の grep の結果を貼ってください。tcpdump の記録はファイルの場所を教えてください。
タスクウォッチドッグ（`task_wdt`）の表示が出るかどうかも見どころです。

## AtomVM に戻す

zenohex_pico のリリース ZIP の中身にある README の手順で書き込みます。手元には
次の 2 つがあります（中の `atomvm-esp32.bin` だけが違う）。

- v0.1.0-alpha.3: `~/git/atomvm/AtomVM-img/zxp-alpha3/zenohex_pico_atomvm_esp32s3_artifact_zenoh-pico-1.10.2-6a881c21/`
- v0.1.0-alpha.5: `~/git/atomvm/AtomVM-img/zxp-alpha5/zenohex_pico_atomvm_esp32s3_artifact_zenoh-pico-1.10.2-6a881c21/`

esp32_zid_check の [mix.exs](../esp32_zid_check/mix.exs) で使う zenohex_pico と
同じ版を書き込みます（今は alpha.5）。

```sh
source ~/.espressif/tools/activate_idf_v5.5.5.sh
cd ~/git/atomvm/AtomVM-img/zxp-alpha5/zenohex_pico_atomvm_esp32s3_artifact_zenoh-pico-1.10.2-6a881c21
python -m esptool --chip esp32s3 -p /dev/cu.usbmodem2101 -b 460800 --before default_reset --after hard_reset write_flash "@flash_args"
```

`esptool` の入った Python で実行してください（上の ESP-IDF の環境を有効にして
いれば `python -m esptool` が使えます）。そのあと、確認したいアプリ
（esp32_zid_check など）を `mix flash` で書き込みます。NVS の Wi-Fi の設定は
消えていないはずです。
