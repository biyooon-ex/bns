# migsvtree への引き継ぎ（bns から、2026-12-11）

migsvtree からの変更依頼（`~/git/mig/migsvtree/docs/bns_requests_handoff.md`）への
回答。依頼 1、2-a、2-b、3 はすべて bns（`~/git/bns`、main）に入れた。Mac では
Zenohex と ZenohexPico の両方でテストが通っている（84 件）。**ESP32 の実機での
確認はまだ**（2026-12-11 に行う予定。結果は bns の設計メモ 7.7 に書く）。

bns 側の決定の記録は `~/git/bns/docs/design_notes.md` の決定 30〜33 と 7.7 にある。

## 依頼と違うところ（先に読んでほしい点）

| 点 | 依頼 | bns の実装 |
| --- | --- | --- |
| ポーリングの既定の間隔 | 100 ms | **1000 ms**（ESP32 の get は 1 回約 100 ms かかり、100 ms ではポーリング役が時間の半分ほど NIF の中で止まるため） |
| delete | （明記なし） | **知らせない**（両方の実装で。ZenohexPico には delete もキーが消えたことを知る手段も無い） |
| `ref` の中身 | （未定） | watch を受け持つプロセスの pid。型は opaque の `Bns.Zenoh.Watch.ref()` なので、pid として扱わないこと |
| 間隔の変更 | `set_poll_interval/1`（仮） | `Bns.Zenoh.set_poll_interval(ref, ms)`。次の回から効く |
| 重複の判定 | キーとタイムスタンプ（無ければ中身） | 同じ。subscriber に届く Sample にもルーターのタイムスタンプが付くことを確かめた（未確認の点は解消） |

## 依頼 1: `:session` と `:zid` の `{M, F, A}`、`Bns.child_spec/1`

- `Bns.start_link/1` の `:session` と `:zid` は、値そのものか `{M, F, A}`。
  `{M, F, A}` は bns の `init` で `apply(M, F, A)` し、**返り値をそのまま**使う
  （`{:ok, _}` でくるまない）。`:zid` は UUID の形でもルーター上の表記でもよい。
- `Bns.child_spec/1` がある。id は `:name`（既定 `Bns`）。`type: :worker`、
  `restart: :permanent` を明示している。
- 依頼書の例の形（`one_for_all` の部分木の先頭にセッションを持つプロセス、
  その後ろに `{Bns, session: {M, F, A}, zid: {M, F, A}, blid: ...}`）で、
  セッションを持つプロセスを kill すると、bns が新しいセッションで同じ buid の
  まま `:registered` に戻ることを、Mac で両方の実装について確かめた。
- `:zid` の MFA は ZenohexPico に `Session.info/1` が入るまでのもの。入ったら
  ZenohexPico でも `:zid` は要らなくなる（bns の決定 29）。

## 依頼 2-a: `Bns.Zenoh` を公開の API にした

互換性を保つ約束に含めるのは次の関数（bns の決定 31）。

| 関数 | Zenohex | ZenohexPico |
| --- | --- | --- |
| `default_impl()` | BEAM では `Zenohex` | AtomVM では `ZenohexPico` |
| `put(impl, session, key, payload)` | 使える | 使える |
| `get(impl, session, selector, timeout)` | 使える | 使える |
| `delete(impl, session, key)` | 使える | `{:error, :unsupported}` |
| `zid(impl, session)` | ルーター上の表記で返す | `{:error, :unsupported}` |
| `timestamp_time(timestamp)` | タイムスタンプの時刻の部分 | 同じ |
| `watch(impl, session, key_expr, pid, opts)` | subscriber | get でポーリング |
| `unwatch(ref)` | 使える | 使える |
| `set_poll_interval(ref, ms)` | 何もしない（`:ok`） | 使える |

- `get/4` の返り値は、`:put` の返答だけを
  `%{key_expr: binary, payload: binary, timestamp: binary | nil}` の map にした
  リスト。誰も答えなければ、どちらの実装でも `{:ok, []}`。
- タイムスタンプは `"<RFC 3339、小数 9 桁、UTC>/<ZID>"`。時刻の部分は文字列の
  比較で時間順になる（`timestamp_time/1` で取り出す）。
- `Bns.Zenoh` ごと別ライブラリに切り出すのは、3 つ目の利用者が出たとき。

## 依頼 2-b: `watch` / `unwatch` / `set_poll_interval`

```elixir
@spec Bns.Zenoh.watch(impl, session, key_expr, pid, opts) ::
        {:ok, Bns.Zenoh.Watch.ref()} | {:error, term()}
@spec Bns.Zenoh.unwatch(ref) :: :ok
@spec Bns.Zenoh.set_poll_interval(ref, pos_integer()) :: :ok | {:error, term()}
```

### メッセージ（両方の実装で同じ）

```elixir
{:zenoh_watch, ref, %{key_expr: k, payload: p, timestamp: t}}
```

### 知らせ方

- `key_expr` に当たる Storage の今の値を一度知らせ、その後は新しい値を知らせる。
- キーごとに、最後に知らせた値より新しいものだけを知らせる。タイムスタンプの
  時刻が同じか古ければ捨てる（同じ時刻で ZID の部分が違うときは別の値として
  知らせる）。タイムスタンプが無い値は payload で比べる。
- 今の値と ZenohexPico のポーリングは get で Storage を読むので、zenohd に
  `key_expr` を含む Storage（例: `migsvtree/**`）が要る。無いと、ZenohexPico では
  何も届かない。
- 間の値は抜けることがある（ポーリングの間に何度も書かれたとき）。
- delete は知らせない。消えたあとで同じキーに書かれれば、新しい値として知らせる。
- `watch` が `{:ok, ref}` を返す前に、最初の通知がもう `pid` のメールボックスに
  入っていることがある。`^ref` で受ければ問題ない。

### opts（ZenohexPico だけが使う。Zenohex では無視）

- `poll_interval_ms:` 既定 1000。前の get が終わってから次の get を始めるまで。
- `poll_get_timeout_ms:` 既定 500。get 1 回の時間切れ。AtomVM では、zenohd に
  届かないときにスケジューラのスレッドが止まる時間の上限になる。
- 正の整数でなければ `{:error, :invalid_poll_interval}` /
  `{:error, :invalid_poll_get_timeout}`。

### 始まりと終わり

- 最初の get は `watch` の中で行い、失敗したら `watch` が `{:error, reason}` を
  返す。ZenohexPico のポーリング中の get の失敗は、次の回にやり直す（知らせない）。
- Zenohex の最初の get の時間切れは 1000 ms に固定。
- watch のプロセスは呼び出し元とリンクしない。`pid` を monitor し、`pid` が
  終われば止まる。`unwatch(ref)` でも止まる（止まったあとに呼んでも `:ok`）。
- `set_poll_interval/2` は、止まった watch には `{:error, :not_found}`。すでに
  予約した回はそのままで、その次から新しい間隔になる。
- **セッションが閉じても watch は止まらない**。watch を使うプロセスをセッションを
  持つプロセスと同じ `one_for_all` の部分木に置けば、セッションが落ちたときに
  `pid` ごと止まり、起動し直したときに新しいセッションで watch し直せる。

### 例

```elixir
{:ok, ref} =
  Bns.Zenoh.watch(Bns.Zenoh.default_impl(), session, "migsvtree/v0.1/inbox/#{buid}/**", self())

receive do
  {:zenoh_watch, ^ref, %{key_expr: key, payload: payload}} -> {key, payload}
end
```

### ESP32 での注意

- ポーリングは get の繰り返しなので、keep-alive を直した zenoh-pico で作った
  AtomVM のファームウェア（`~/git/bns/experiments/atomvm_patched_fw`）が必要。
  直していないと、get のたびに約 10 秒後にルーターからセッションを切られる。
- watch 1 つにつき、間隔ごとに get が 1 回走る。ESP32 では 1 回約 100 ms なので、
  watch の数を増やすより、キー式をまとめて 1 つにするほうがよい。

## 依頼 3: UUID の形の blid を拒む

- 8-4-4-4-12 の 16 進とハイフン（大文字・小文字を問わない）の形の blid は
  `{:error, :invalid_blid}`（bns の決定 33。決定 7 への追加）。
- `Bns.uuid?/1` を公開した。true なら buid、false なら blid として扱えばよい。
  AtomVM でも使える（`Regex` を使わずバイナリのパターンマッチ）。

```elixir
iex> Bns.uuid?("386066b2-b972-5297-8d92-81cd5464fe35")
true
iex> Bns.uuid?("cores3")
false
```

## まだ確かめていないこと

ESP32（CoreS3）での確認は 2026-12-11 に行う。手順は
`~/git/bns/experiments/esp32_bns_check/README.md` の「4. Supervisor と watch の
確認」。特に次の点。

1. AtomVM の `Supervisor` が `{Bns, opts}` の形の子と MFA の指定で bns を起動
   できるか（AtomVM の関数の一覧に `Supervisor.child_spec/2` はあるので、動く
   見込み）。
2. ポーリングの watch が ESP32 で期待どおりに知らせるか、間隔の変更が効くか、
   空きメモリがどれだけ減るか。
3. セッションを持つプロセスを kill したとき、部分木ごと起動し直して bns と
   watch が新しいセッションで続くか。

結果によって API を変える必要が出たら、改めて知らせる。
