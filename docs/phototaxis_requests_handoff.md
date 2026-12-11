# phototaxis から bns への依頼（2026-12-11）

Nerves の phototaxis（`~/git/phototaxis`）を migsvtree v0.2.1 と bns（83efe4e）に
移し、BeagleBone Green 2 台（blid `"afo"` と `"bar"`）で、引き継ぎが往復とも
動くことを実機で確かめた。その確認で、zenohd を再起動した直後に名前が引けない
時間があることがわかったので、まとめる。

この文書は、`~/git/bns` で開いた別のセッションが読む前提で書いている。
phototaxis のセッションでのやり取りは引き継がれないので、必要なことはここに
書いた。git の commit と push はユーザーが行う。

**急ぎではない**。phototaxis はこのままでも、遅くとも 1 分ほどで元に戻る
（節 3）。決めてほしいのは、bns として直すか、それとも決定 16 のとおりと
割り切って README に書くか、である（節 4）。

---

## 1. 起きたこと

構成: zenohd 1.10.2（Mac、`bns/**` と `migsvtree/**` の Storage はメモリ）、
各ボードは Zenohex 0.10.2 の client。bns は既定の設定
（`check_interval: 60_000`）。

1. afo と bar が bns に登録され、引き継ぎが往復で動いていた。
2. zenohd を止め、afo を再起動した。afo はセッションが開けないので、開き直しを
   2 秒ごとにやり直していた（bns も Handoff もまだ起動していない）。
   bar は起動したままで、セッションは zenohd につながり直すのを待っていた。
3. zenohd を起動し直した（07:32 ごろ。Storage は空になった）。
   - bar のセッションは自動でつながり直した。bar の `Bns.status/0` は
     `:registered` のまま。
   - afo はセッションを開き、bns を起動して `:registered` になった。
4. afo から bar へ引き継ごうとした（07:32:05、セッションが開いてから約 2 秒後）。
   `Bns.buid_of("bar", fresh: true)` に当たる引き方で `{:error, :not_found}`
   になり、migsvtree は `{:error, {:no_such_destination, "bar"}}` を返した。
5. 07:35 に引き直すと、bar は見つかり、引き継ぎもできた。

その間、bar の `Bns.status/0` はずっと `:registered` だった。

## 2. 原因（bns のコードを読んだ範囲）

- Storage がメモリなので、zenohd の再起動で `bns/v1/name/**` のレコードが
  すべて消える。
- bar のセッションは自動でつながり直し、ZID も変わらない。そのため bar の bns は
  何も気づかない。
- `Bns.Server` は、`:registered` のあいだ `check_interval`（既定 60 秒）ごとに
  確かめ、自分のレコードが無ければ書き直す（決定 16、`probe_and_claim/3`）。
  レコードが戻るのはこの確認のときで、zenohd の再起動から**最大で
  `check_interval` のあいだ**、ほかの BEAM からは `:not_found` に見える。

決定 16 の「間隔は 60 秒を目安」のとおりの振る舞いで、不具合ではないと理解して
いる。

## 3. phototaxis への影響

- phototaxis では、照度が下がっているあいだ毎秒 `migrate_out` をやり直すので、
  実際の使い方では遅くとも約 60 秒で引き継げる。ツリーは送る側に残る
  （migsvtree は宛先が見つからないとツリーを止めない）。
- 困るのは、**`:not_found` が「相手がいない」に見える**こと。
  migsvtree は `:not_found` を `{:no_such_destination, to}` にするので、
  ログからは相手が落ちているのか、名前がまだ戻っていないだけなのか、区別が
  つかない。
- zenohd を再起動したときにしか起きない。RPi2 の zenohd（`~/git/nerves_zenohd`）
  に移したあとは、RPi2 の再起動や電源断でも起きる。

## 4. 依頼

### 4-1. README に書く（最低限）
「How it works」の、zenohd の再起動のあと名前が戻るまでの説明を足してほしい。
例えば次の内容。

- Storage をメモリにしていると、zenohd を再起動すると名前のレコードは消える。
- つながったままの BEAM は、次の確認（`check_interval`、既定 60 秒）で書き直す。
  それまでは、ほかの BEAM からは `{:error, :not_found}` に見える。
- 早く戻したいときは `check_interval` を短くする（コストは、確認 1 回ごとの
  get 2 本）。

### 4-2. 早く戻す仕組み（検討してほしい）
次のどれにするかは bns 側で決めてほしい。どれも phototaxis は急がない。

1. **ルーターが入れ替わったら、すぐに確かめる**。zenohd を再起動すると、
   ルーターの ZID が変わる（`@/*/router` で見えるもの）。前の確認のときの
   ルーターの ZID を覚えておき、変わっていたら、`:registered` でも
   `retry_interval` の間隔に戻す。ただしこれだけでは、気づくのは次の確認の
   ときなので、間隔そのものは縮まらない。何かの合図（下の 2）と組み合わせる
   必要がある。
2. **Zenohex では、つながり直しを合図にする**。Zenohex 0.10 には
   `Zenohex.Liveliness`（liveliness token と、その subscriber）がある。
   例えば、ルーターがつながり直したことを、何かの subscriber で受け取れれば、
   そのときにすぐ確かめられる。ZenohexPico（alpha.5）でできるかは確かめて
   いない。ESP32 では今までどおり `check_interval` にまかせてもよい。
3. **既定の `check_interval` を短くする**。Zenohex では get 2 本は軽いので、
   例えば 10 秒にする。ESP32 では get がスケジューラを塞ぐ
   （migsvtree の `docs/zenohex_pico_handoff.md`「ESP32 では get が
   スケジューラを塞ぐ」）ので、VM ごとに既定を変える手もある。
4. **今のままにして、4-1 だけ書く**。急ぐアプリは `check_interval` を自分で
   短くする。

phototaxis としては 4 でも困らない。必要になったら、phototaxis の
`Phototaxis.Zenoh` で `Bns` を起動するときに `check_interval:` を渡す。
今は渡していない（既定の 60 秒）。

### 4-3. （任意）`:registered` の意味
`Bns.status/0` は、Storage からレコードが消えても、次の確認までは
`:registered` を返す。「この BEAM が前の確認のときに名前を持っていた」という
意味だと README に書いてあると、調べるときに迷わない。

## 5. 確かめ方

1. zenohd を README の設定で起動し、Zenohex の BEAM を 2 つ（blid `a` と `b`）
   起動して、両方が `:registered` になるのを待つ。
2. zenohd を止めて、すぐに起動し直す。
3. `a` で `Bns.buid_of("b", fresh: true)` を 1 秒ごとに呼ぶ。
   今の bns では、`b` の次の確認（最大 60 秒後）までは `{:error, :not_found}`、
   そのあとは `{:ok, buid}` になるはず。その間、`b` の `Bns.status/0` は
   `:registered` のまま。
