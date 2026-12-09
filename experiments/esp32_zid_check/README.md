# esp32_zid_check

bns の設計メモ [docs/design_notes.md](../../docs/design_notes.md) の 2.3
（buid を Zenoh の ZID にし、生存確認をルーターの接続一覧で行う案）を、ESP32
の実機（M5Stack CoreS3、AtomVM + zenohex_pico）で確かめるためのアプリです。
開発機（Zenohex）では確認済みで、ここでは ESP32（zenoh-pico）でも同じことが
成り立つかを見ます。

画面は使わず、結果はすべてシリアル（115200bps）に出します。

1 回目の実行（2026-12-09）の結果は設計メモ 2.3 の「ESP32 での確認」にあります。
この版は、その結果を受けて直した 2 回目用です。

## 確かめること

セッションは「open が ok を返し、続けて `@/*/router` の get が通ったら使える」と
みなします。1 回目の実行で、リセット直後は open が ok でも使えないことがあった
ためです。使えなければ閉じて 1 秒ごとに開き直し、起動からの時間を出します。

| # | 確かめること | 設計メモ |
| --- | --- | --- |
| 1 | ZID A で開けるか。リセット直後に使えるようになるまでの時間 | 2.3 の 5、ESP32 の 2 |
| 2 | ZID A が一覧に、zenoh-pico の読み違いを含めた表記で載っているか | ESP32 の 1 |
| 3 | 同じ ZID で 2 本目を開いたとき、2 本目と 1 本目がそれぞれ使えるか | 2.3 の 3 |
| 4 | Storage から get した返事に、ルーターのタイムスタンプが載るか | 2.3 の 6、3.5 の案 B |
| 5 | 読み違いを打ち消す文字列で開くと、本来の表記で載るか | ESP32 の 1 |
| 6 | 最後のバイトが `00` の UUID（逆順にすると先頭が 0）の表記 | 2.3 の 2 |
| 7 | リセットや電源断のあと、一覧から消えるまでの時間 | 2.3 の 5 |

使う ZID:

| | `:session_zid` に与える文字列 | ルーター上の表記（読み違いを含む） |
| --- | --- | --- |
| A（1〜4, 7） | `01234567-89ab-cdef-0123-456789abcdef` | `efcdab8967450301efcdab8967452301` |
| A の打ち消し版（5） | `01234567-89ab-cdef-01-23456789abcdef` | `efcdab8967452301efcdab8967452301`（本来の表記） |
| B（6） | `11223344-5566-7788-99aa-bbccddeeff00` | `ffeeddccbb0a998877665544332211` |

zenoh-pico の読み違いについては [lib/esp32_zid_check/zid.ex](lib/esp32_zid_check/zid.ex)
の説明を見てください。

## 必要なもの

- M5Stack CoreS3（zenohex_pico v0.1.0-alpha.5 入りの AtomVM を書き込み済みのもの）。
  アプリが使う zenohex_pico（[mix.exs](mix.exs)）とファームウェアの版を揃えます。
  設計メモ 2.3 の 1〜3 回目は v0.1.0-alpha.3 で、5 回目からは v0.1.0-alpha.5。
  alpha.5 のファームウェアは手元では
  `~/git/atomvm/AtomVM-img/zxp-alpha5/zenohex_pico_atomvm_esp32s3_artifact_zenoh-pico-1.10.2-6a881c21/`
  にあります（書き込み方は [../esp32_pico_keepalive/README.md](../esp32_pico_keepalive/README.md)
  の「AtomVM に戻す」）
- Mac の zenohd（Homebrew の v1.10.2 で確認）。REST と storage_manager の
  プラグインを使います

RPi（nerves_zenohd）の zenohd は Storage の対象が `Elixir.MigSVtree.Handoff/**`
だけなので 4 が「NO REPLY」になり、7 を Mac から見るための REST もありません。
Mac の zenohd を使ってください。

## 準備

### 1. avm_deps

`avm_deps/` は zenohex_coreS3_check からコピー済みです（git には含めません）。
無い場合は、zenohex_pico のリリース ZIP の `avm_deps` か、
`~/git/atomvm/zenohex_coreS3_check/avm_deps` をこのディレクトリにコピーします。

### 2. Wi-Fi の設定

zenohex_coreS3_check で NVS に SSID とパスワードを入れてあれば、そのまま使えます。

### 3. 接続先を設定する

[lib/esp32_zid_check/net.ex](lib/esp32_zid_check/net.ex) の `@router` を Mac の
アドレスに合わせます。今は `tcp/192.168.10.110:7447` です（1 回目はこれで
つながりました）。

### 4. シリアルポート

[mix.exs](mix.exs) の `flash` エイリアスの `--port` を合わせます
（`ls /dev/cu.usbmodem*`）。

## 手順

### 1. Mac で zenohd をログ付きで起動する

```sh
cd ~/git/bns/experiments/esp32_zid_check
RUST_LOG=zenoh=debug zenohd -c zenohd_bns_check.json5 2>&1 | tee zenohd.log
```

ルーター側でセッションが拒否されたり閉じられたりしたかを、あとで `zenohd.log`
から探します（`zenohd.log` は git に含めません）。debug だと行が多いので、
見るときは ZID で絞ります。

```sh
grep -E "efcdab8967450301efcdab8967452301|ffeeddccbb0a998877665544332211|efcdab8967452301efcdab8967452301" zenohd.log
```

### 2. 別の端末で、ZID A の出入りを見張る

```sh
./watch_sessions.sh
```

ZID A（読み違いを含めた表記）がルーターの一覧に載ったり消えたりするたびに、
時刻つきで 1 行出します（`present` / `absent`）。

### 3. 書き込んで、ログを見る

```sh
export MIX_TARGET=avm_esp32
mix deps.get
mix flash        # 確認 1〜7。get しないモードは mix flash_idle（下の節）
tio /dev/cu.usbmodem2101 -b 115200
```

確認 1〜6 は起動後すぐに流れ、7 に入ると 10 秒ごとに `watch:` の行が出ます。

### 4. 確認 7：リセットと電源断

`watch:` が出始めてから、次の 2 つを試します。

1. **リセットボタン**: 再起動後の確認 1 で、`UNUSABLE` や `open failed` が何回
   続いてから `open ok and usable` になるかを見ます。`watch_sessions.sh` の
   `absent` の時刻とも比べます。
2. **電源断**: USB を抜き、電源ボタンを長押しして切ります（CoreS3 は電池で
   動き続けることがあるため）。`watch_sessions.sh` で、切った時刻から `absent`
   になるまでの時間を測ります（Mac の実験では約 8.6 秒）。

## get しないモード

AtomVM 上で、get の外でも zenoh-pico のタスクが動いているか（keep-alive が
送られるか）を確かめるモードです（設計メモ 2.3 の 6 回目）。

```sh
export MIX_TARGET=avm_esp32
mix flash_idle
```

- ZID A で開き、使えるか確かめるために `@/*/router` を 1 回だけ get します。
- そのあと 60 秒間、Zenoh の関数を一切呼ばずに待ちます。5 秒ごとに `idle` の行
  （経過時間と空きメモリ）を出すだけです。
- 60 秒たったら 1 回 get して結果を出し（`get after idle`）、また 60 秒待つ、を
  繰り返します。

見どころ:

- `watch_sessions.sh` で、ZID A が open の約 10 秒後に `absent` になるか。
  ならなければ、get の外でも keep-alive が送られています。
- zenohd のログで、閉じた理由が `expired after 10000 milliseconds` か。
- `get after idle` が失敗するか。
- タスクウォッチドッグ（`task_wdt`）が出るか。

確認 1〜7 に戻すときは `mix flash` です（どちらもコンパイルし直してから書き込む）。

## 結果の記録

結果は設計メモ 2.3 に書き足します。シリアルのログ、`watch_sessions.sh` の出力、
`zenohd.log` の ZID で絞った行を貼ってください。特に見たいのは次の点です。

| 項目 | 見るところ |
| --- | --- |
| 1. リセット後に使えるまでの時間 | `UNUSABLE` の回数と、`open ok and usable` の時刻 |
| 2. ZID A の表記 | `LISTED as zenoh-pico misreads it` が出るか |
| 3. 同じ ZID の 2 本目 | `second open` / `second usable` / `first usable` |
| 4. タイムスタンプ | `put: :ok` のあとの `timestamp` |
| 5. 打ち消し版 | `LISTED as intended` が出るか |
| 6. ZID B の表記 | `LISTED as zenoh-pico misreads it` が出るか |
| 7. 電源断から `absent` まで | `watch_sessions.sh` の時刻 |
| ルーター側 | `zenohd.log` に拒否や close の記録があるか |

## ファイル

| ファイル | 中身 |
| --- | --- |
| [lib/esp32_zid_check.ex](lib/esp32_zid_check.ex) | 確認 1〜7 の流れ |
| [lib/esp32_zid_check/zid.ex](lib/esp32_zid_check/zid.ex) | ルーター上の表記の計算（読み違いの再現を含む）、打ち消し用の文字列、管理用 JSON から ZID を取り出す関数 |
| [lib/esp32_zid_check/net.ex](lib/esp32_zid_check/net.ex) | Wi-Fi 接続と、ZID を指定したセッションの open |
| [zenohd_bns_check.json5](zenohd_bns_check.json5) | Mac で動かす zenohd の設定（`bns/**` の Storage、REST） |
| [watch_sessions.sh](watch_sessions.sh) | ルーターの一覧に ZID が載っているかを見張るスクリプト |
