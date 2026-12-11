# esp32_bns_check

bns を ESP32（M5Stack CoreS3、AtomVM + zenohex_pico）で動かし、Mac の Zenohex の
ノードと互いに名前を引けるかを確かめるアプリです（設計メモ 7 章の段階 4）。
画面は使わず、結果はすべてシリアル（115200bps）に出します。

## 確かめること

1. AtomVM で bns が動くか（`JSON`、`:crypto`、ETS、GenServer など）。起動時に
   `Bns.Platform.atomvm?/0`、既定の Zenoh ライブラリ、device_seed（eFuse の MAC）
   を出します。
2. `Bns.Zid.new/0` の ZID で開いたセッションが、ルーター上で bns の計算どおりの
   表記で載り、名前 `cores3` を名乗れるか（状態が `:registered` になるか）。
3. Mac のノード（`mac`）と ESP32 のノード（`cores3`）が、互いに `list` と
   `buid_of` で見えるか。
4. 同じ名前の取り合い（Mac のノードを `cores3` で動かす）。
5. ESP32 をリセットしたとき、名前が消えてまた戻るか。
6. 空きメモリと、`list`（キャッシュを使わない）にかかる時間。

## 必要なもの

- M5Stack CoreS3。`experiments/atomvm_patched_fw` のファームウェア（AtomVM
  v0.7.0-beta.0 + zenohex_pico v0.1.0-alpha.5、受信の時間切れの修正入り）を
  書き込み済みのもの。Wi-Fi の SSID とパスワードは NVS に入っている前提です
  （esp32_zid_check と同じ）。
- Mac の zenohd（Homebrew の v1.10.2）。`192.168.10.110:7447` で ESP32 から
  届くこと（接続先は [lib/esp32_bns_check/net.ex](lib/esp32_bns_check/net.ex) の
  `@router`）。
- `avm_deps/` は esp32_zid_check からコピー済みです（git には含めません）。無ければ
  `cp -R ~/git/bns/experiments/esp32_zid_check/avm_deps ~/git/bns/experiments/esp32_bns_check/`。

## 手順

ターミナルを 3 つ使います。

### 1. zenohd（ターミナル 1）

```sh
zenohd -c ~/git/bns/experiments/esp32_bns_check/zenohd_bns.json5
```

### 2. ESP32 に書き込んでシリアルを見る（ターミナル 2）

ボードに AtomVM が入っていないとき（esp32_pico_keepalive の ESP-IDF のアプリを
書いたままのときなど）は、先にファームウェアを書き込みます。
`~/git/bns/experiments/atomvm_patched_fw/firmware/` は 2026-12-09 の 10 回目に
ビルドしたもので、zenoh-pico には受信の時間切れの修正（`tcp_esp32_rcvtimeo`）だけが
入っています。UUID の読み違いは直していないので、`Bns.Zid.new/0` の回避策を
そのまま確かめられます。

```sh
source ~/.espressif/tools/activate_idf_v5.5.5.sh
cd ~/git/bns/experiments/atomvm_patched_fw/firmware
python -m esptool --chip esp32s3 -p /dev/cu.usbmodem2101 -b 460800 --before default_reset --after hard_reset write_flash "@flash_args"
```

続けてアプリを書き込みます（tio はシリアルを閉じておく）。

```sh
cd ~/git/bns/experiments/esp32_bns_check
ZENOHEX_PICO_AUTO_GIT_CLONE=1 mix deps.get
ZENOHEX_PICO_AUTO_GIT_CLONE=1 mix flash
tio /dev/cu.usbmodem2101 -b 115200
```

`ZENOHEX_PICO_AUTO_GIT_CLONE=1` は、zenohex_pico が開発機用の部分を作るときに
zenoh-pico を取ってくるのを、聞き返さずに行わせるためです。`mix flash` は
ボードのパーティション表を読んで main.avm に書きます。

### 3. Mac のノード（ターミナル 3）

```sh
cd ~/git/bns && mix run ~/git/bns/experiments/esp32_bns_check/mac_node.exs
```

名前の取り合いを見るときは、いったん Ctrl-C 2 回で止めてから、

```sh
cd ~/git/bns && mix run ~/git/bns/experiments/esp32_bns_check/mac_node.exs cores3
```

### 4. Supervisor と watch の確認（2026-12-11 に追加、ターミナル 4）

2026-12-11 から、アプリは `one_for_all` の Supervisor の下に
`ZenohSession`（セッションを持つ）、bns（`:session` と `:zid` を `{M, F, A}` で
渡す）、`Inbox`（`Bns.Zenoh.watch/5` で `bns/check/inbox/**` を見る）を並べて
起動します（bns の決定 30、32）。手順 1〜3 はそのままで、Mac から値を書きます。

```sh
cd ~/git/bns && mix run ~/git/bns/experiments/esp32_bns_check/mac_feed.exs msg hello
cd ~/git/bns && mix run ~/git/bns/experiments/esp32_bns_check/mac_feed.exs burst 10 100
cd ~/git/bns && mix run ~/git/bns/experiments/esp32_bns_check/mac_feed.exs delete msg
cd ~/git/bns && mix run ~/git/bns/experiments/esp32_bns_check/mac_feed.exs interval 200
cd ~/git/bns && mix run ~/git/bns/experiments/esp32_bns_check/mac_feed.exs kill
```

期待すること:

1. 起動時に `[session] opened`、`bns started`、`[inbox] watching ...` が出て、
   状態が `:registered` になる（AtomVM の `Supervisor` が `{Bns, opts}` と MFA で
   動く）。zenohd に前の値が残っていれば、`(already there)` 付きで一度だけ出る。
2. `msg hello` が約 1 秒以内に `[inbox] bns/check/inbox/msg = "hello"` で出る。
   同じ値は二度出ない。
3. `burst 10 100`（100 ms ごとに 1〜10）は、間隔 1000 ms では途中が抜けて、
   最後の `"10"` は必ず出る。
4. `delete msg` は何も出ない。
5. `interval 200` のあと、`burst 10 100` の抜けが減る（次の回から 200 ms）。
6. `kill` で `[session] opened` が新しい ZID で出直し、bns が新しいセッションで
   `:registered` に戻り、watch も続く（`kill` 自体は `(already there)` になり、
   繰り返し kill されない）。
7. 空きメモリが watch を足す前（約 103,500 バイト）からどれだけ減るか。

Mac で同じキーを Zenohex で watch して比べるときは
`cd ~/git/bns && mix run ~/git/bns/experiments/esp32_bns_check/mac_feed.exs watch`。

## 結果

2026-12-10 に実行した。詳しくは設計メモ（`docs/design_notes.md`）の 7.4
「ESP32 の実機」。

- 起動時の表示、名乗りと引き、名前の取り合い（Mac が `:conflict`）は期待どおり。
- ESP32 をリセットすると約 7 秒で名乗り直し、名前は ESP32 のままだった
  （lease の 10 秒が切れる前後に戻ってくるので、Mac が取る隙が無い）。
- 空きメモリは約 103,500 バイトで安定。`list(fresh: true)` は約 215 ms。
- ESP32 の電源を約 68 秒切ると、Mac が `cores3` を引き継いだ。電源を入れ直した
  ESP32 は `{:conflict, {:name_taken, <Mac の buid>}}` になった。

2026-12-11 に 4（Supervisor と watch）を実行した。詳しくは設計メモの 7.7。

- AtomVM の Supervisor の下で、MFA の指定で bns が起動し `:registered` になった。
- watch: 1 回だけ届く、間の値は抜けて最後の値は届く、delete は届かない、
  `interval 200` で次の回から約 231 ms おきになる、のいずれも期待どおり。
- `kill` で部分木ごと起動し直し、新しい ZID で bns も watch も続いた。古い
  セッションはルーターから消えていた。
- 空きメモリは約 92,700 バイト（bns だけのときより約 10.8 KB 少ない）。kill を
  4 回して 88,900〜90,900 の間で揺れ、kill のたびに減り続けることはなかった。
- 続けて `kill` を 20 回（30 秒おき）。20 回とも起動し直して `:registered` と
  watch に戻った。kill の 20 秒後の空きメモリは 89,136 から 87,888 へ、1 回
  あたり約 60〜80 バイトずつ下がった（20 回目のあとは 88,872 に戻った）。
  ターミナル 3 で使ったのは
  `cd ~/git/bns && for i in $(seq 1 20); do mix run ~/git/bns/experiments/esp32_bns_check/mac_feed.exs kill; sleep 30; done`。
