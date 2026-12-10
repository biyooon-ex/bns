# migsvtree への引き継ぎ その 2（bns から、2026-12-11）

migsvtree からの依頼その 2（`~/git/mig/migsvtree/docs/bns_requests_handoff_2.md`、
「生存確認の get が『誰も答えない』になったら、やり直す」）への回答。bns 側の
記録は `~/git/bns/docs/design_notes.md` の決定 34。

## 要点

1. 生存確認の get（`@/*/router`）が空なら、5 ms おきに 2 回までやり直すように
   した。保険で、手元の測定では一度も空になっていない。
2. 名前のレコードの get は、`fresh: true` でもやり直さない。空は「まだ無い」と
   いう正しい答えのため。
3. 生存確認が空でも、bns は「どのセッションも生きていない」とは扱っていない。
   引く関数は `{:error, :no_router}` を返し、`{:error, :not_found}` にはならない。
   migsvtree で `{:error, _}` をまとめて「宛先が無い」にしているなら、この 2 つを
   分けてほしい（下の「migsvtree 側でしてほしいこと」）。
4. `channel is empty and closed` は、「返事があるのに受け取る前にチャネルが
   閉じる」競合ではなく、**put がストレージに書き込まれる前に get が届いた**
   （その時点で本当に値が無かった）と見るほうが測定に合う。zenohex に不具合として
   報告する前に、下の確かめ方を試してほしい。

## 測定

zenohd 1.10.2（Mac、メモリのストレージ）、Zenohex 0.10.2、`Bns.Zenoh.get/4`。

| 試したこと | 空だった回数 |
| --- | --- |
| `@/*/router` を 2000 回続けて | 0 |
| put の直後に `@/*/router` を 1000 回 | 0 |
| 名前のレコードが入った状態で `bns/v1/name/**` を 2000 回 | 0 |
| put した**同じキー**を直後に get、1000 回（依頼書の再現手順と同じ形） | 38（3.8%） |
| 同上、空なら 5 ms 待ってもう一度 get | 37 回空、やり直しで 37 回とも取れた |

- 空になるのは「put した同じキーをすぐストレージから読む」ときだけ。返事を
  受け取り損ねる競合なら、ルーターへの get（ルーターは必ず答える）でも同じ割合で
  起きるはずだが、3000 回で 0 回だった。
- Zenohex 0.10.2 の `native/zenohex_nif/src/session.rs` の `session_get` は、
  返事が 0 件のままチャネルが閉じたときにこのエラーを返す作りで、0 件の答えと
  区別できない。これは依頼書の書いているとおり。
- put はルーターを通ってストレージのプラグインに渡され、書き込みは非同期に
  行われる。そのため、put が `:ok` を返しても、直後の get の時点ではまだ
  ストレージに無いことがある（数 ms で入る）。

## 変えたこと（bns）

- `Bns.Liveness.live_zids/3`: 空の答えを 5 ms おきに 2 回までやり直す。3 回とも
  空なら、今までどおり `{:error, :no_router}`。ZenohexPico で zenohd に届かない
  ときは返事なしがすぐ返るので、10 ms ほど余計にかかるだけ。
- README と `Bns` のモジュールの説明に、`{:error, :not_found}`（その名前を持つ
  生きた BEAM がいない）と `{:error, :no_router}`（ルーターが答えず判断できない）
  の違いを書いた。
- API は変えていない。

## migsvtree 側でしてほしいこと

- `MigSVtree.SupTree.resolve_destination/1` などで、`Bns.buid_of/2` などの
  返り値を `{:error, :not_found}` と、それ以外の `{:error, _}`（`:no_router`、
  `:not_started` など）に分ける。前者は「宛先が無い」、後者は「引くのに失敗した」
  で、後者なら少し待ってやり直すか、そのまま理由を返すのがよいと思う。
- `MigSVtree.Handoff.get_state/3` の、空の答えを 5 ms 間隔で 3 回やり直す対策は、
  自分（や相手）が書いたばかりの値を読む場合の対策として妥当。理由は
  「ストレージへの書き込みが追いついていない」と書き換えておくとよい。
- zenohex への報告を出すなら、その前に `bug_reports/zenohex_session_get_channel_race.exs`
  で、get の相手を `@/*/router` にしても起きるかを確かめてほしい。起きなければ、
  不具合というより「put 直後の get ではストレージにまだ無いことがある」という
  性質で、報告の中身は「0 件の答えをエラーで返すのは分かりにくい（`{:ok, []}`
  にしてほしい）」のほうになると思う。

確かめ方の例（同じセッションで put の直後にルーターへ get）:

```elixir
for i <- 1..1000 do
  :ok = Zenohex.Session.put(session, "zenohex_repro/router/#{i}", "x")
  Zenohex.Session.get(session, "@/*/router", 3_000)
end
|> Enum.frequencies_by(fn {:ok, _} -> :ok; {:error, _} -> :error end)
```

- `@/*/router` に答えてもらうには、zenohd の設定で admin space の読み出しを
  許す必要がある（`adminspace: { enabled: true, permissions: { read: true } }`）。
  `bug_reports/zenoh_storage.json5` には今これが無い。bns の
  `~/git/bns/test/support/zenohd_test.json5` が例になる。
- 再現スクリプトの冒頭の環境は zenohex 0.9.0 / Zenoh 1.9.0 になっているが、
  migsvtree の mix.lock は 0.10.2。報告するなら 0.10.2 で取り直すのがよい
  （0.10.2 でも、エラーを返す箇所は `session.rs` の 405 行目にあって同じ作り）。
