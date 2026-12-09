ESP32 版（v0.1.0-alpha.5、zenoh-pico 1.10.2、M5Stack CoreS3）で、次の 2 つの現象が起きます。どちらも原因は zenoh-pico の側にあり、本家ですでに修正の PR が出ています。zenohex_pico 側での対応は不要と考えています。情報共有のための issue です。

### 1. get のあと、セッションが lease 切れで閉じられる

- 現象: `ZenohexPico.Session.get/3` のあと、ルーターがちょうど 10 秒後に `expired after 10000 milliseconds` でセッションを閉じます。zenoh-pico はその数秒後に自分でつなぎ直します。開いた直後に get すると、ほぼ毎回起きます。
- 原因: zenoh-pico の ESP-IDF 向け TCP（`src/link/transport/tcp/tcp_esp32.c`）が、受信の時間切れ（`SO_RCVTIMEO`）を設定していません。そのため受信待ちの `recv()` が戻らず、受信・keep-alive・lease を順に動かす executor が止まります。結果として keep-alive が 3.3 秒おきではなく 7.5 秒おきになり、get のあとは 10 秒を超えることがあります。
- AtomVM や NIF の作りの問題ではありません（#13 とは別の問題です）。AtomVM を使わない ESP-IDF 単体のプログラムでも同じように起きました。
- 本家の PR: https://github.com/eclipse-zenoh/zenoh-pico/pull/1361 （未マージ）
- 確認: この PR と同じ修正を当てた zenoh-pico で AtomVM のファームウェアをビルドし直したところ、60 秒おきに get しても 263 秒以上切れませんでした。

### 2. `:session_zid` の UUID 文字列が正しく読まれない

- 現象: `:session_zid` に標準の形（8-4-4-4-12）の UUID を渡すと、10 バイト目が違う ZID になります。例: `01234567-89ab-cdef-0123-456789abcdef` が、ルーターからは `efcdab8967452301efcdab8967452301` ではなく `efcdab8967450301efcdab8967452301` に見えます。エラーにはなりません。
- 原因: zenoh-pico の `_z_uuid_to_bytes`（`src/utils/uuid.c`）が、4 つ目のハイフンの位置を 2 桁ずれて扱っています。
- 本家の issue と PR: https://github.com/eclipse-zenoh/zenoh-pico/issues/1229 、 https://github.com/eclipse-zenoh/zenoh-pico/pull/1272 （承認済み、未マージ）
- 回避策: 4 つ目のハイフンを 2 桁前にずらした形（`xxxxxxxx-xxxx-xxxx-xx-xxxxxxxxxxxxxx`）で渡すと、意図どおりの ZID になります。

### この issue の扱い

本家の PR がマージされ、zenohex_pico が使う zenoh-pico をその版に上げた時点でクローズする、という扱いを提案します。それまでの間、ESP32 版で上の現象に出会った人がここを見つけられるよう、開いたままにしておければと思います。
