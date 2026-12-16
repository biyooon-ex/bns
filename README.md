# bns — Biyooon Name System

*日本語の説明は後半にあります (Japanese follows the English text).*

bns gives each BEAM a human-readable name over [Zenoh](https://zenoh.io/), in
the manner of mDNS / DNS-SD. A BEAM claims a name such as `"cores3"`, and other
BEAMs on the same Zenoh network look it up. The only server it needs is
`zenohd`; there is no bns daemon.

It runs on the BEAM (Mac, Linux, Nerves) with
[Zenohex](https://github.com/biyooon-ex/zenohex), and on AtomVM (ESP32) with
[ZenohexPico](https://github.com/biyooon-ex/zenohex_pico).

> **Status**: early development (0.2.2). The API may change.

## Terms

| Term | Meaning |
| --- | --- |
| **blid** | The name a BEAM claims. `[a-zA-Z0-9_-]`, 1 to 63 characters. A string in the form of a UUID is not allowed, so `Bns.uuid?/1` tells a buid from a blid. |
| **buid** | A UUID fixed to the device, made from a device-specific value (see below). It does not change across reboots. |
| **ZID** | The Zenoh session ID. It changes every time the session is opened. |

## How it works

- A BEAM that claims a name puts a record `bns/v1/name/<blid>/<buid>` into a
  zenohd storage. The record holds the ZID of its session.
- A record counts only while its ZID is connected to a router. bns reads the
  router's admin space (`@/*/router`) to find the live ZIDs. Records of BEAMs
  that have gone away stay in the storage but are ignored.
- If two live BEAMs claim the same name, the one that claimed it first keeps
  it. The other gets `{:conflict, {:name_taken, buid}}` and retries in the
  background, so it takes the name over when the holder goes away.
- A BEAM that restarts quickly (before its old session's lease of about 10 s
  runs out) keeps its name.
- Lookups read the records with a Zenoh get. The result is cached for 30 s.
  There are no change notifications.
- A BEAM that holds its name checks every `check_interval` (default 60 s)
  that its record is still there, and puts it again if not.

### After zenohd restarts

With a memory storage, restarting zenohd erases all name records. BEAMs whose
sessions reconnect by themselves keep their ZIDs and do not notice; each puts
its record again at its next check, up to `check_interval` (default 60 s)
later. Until then, other BEAMs get `{:error, :not_found}` for its name, as if
it were not there. If names must come back sooner, start bns with a shorter
`:check_interval`; each check costs two Zenoh gets (on ESP32 a get takes about
100 ms and blocks a scheduler, so keep it long there).

## Requirements

- zenohd 1.10.x with a storage on `bns/**` and a readable admin space:

  ```json5
  {
    mode: "router",
    listen: { endpoints: ["tcp/0.0.0.0:7447"] },
    adminspace: { enabled: true, permissions: { read: true, write: false } },
    plugins: {
      storage_manager: {
        storages: { bns: { key_expr: "bns/**", volume: "memory" } },
      },
    },
  }
  ```

- Elixir 1.20 / OTP 29 (as used in development).
- One of Zenohex (`~> 0.9`, tested with 0.10.2) or ZenohexPico
  (`0.1.0-alpha.5`). bns lists both as optional; your application adds the one
  it uses.

## Installation

```elixir
def deps do
  [
    {:bns, "~> 0.2.2"},
    # on the BEAM (Mac, Linux, Nerves)
    {:zenohex, "~> 0.10"}
    # or on AtomVM (ESP32)
    # {:zenohex_pico, "== 0.1.0-alpha.5"}
  ]
end
```

To compile ZenohexPico on a development machine, set
`ZENOHEX_PICO_AUTO_GIT_CLONE=1`. Otherwise it stops and asks whether to fetch
zenoh-pico.

## Usage

bns does not open a Zenoh session. Your application opens one and either
starts bns from the same process, as below, or starts bns as a supervisor
child after the process that holds the session (see "Under a supervisor").
Either way, when the session is opened again, bns starts again with it.

### On the BEAM (Zenohex)

```elixir
{:ok, session} =
  Zenohex.Session.open(
    ~s({mode: "client", connect: {endpoints: ["tcp/192.168.10.110:7447"]}})
  )

{:ok, _pid} = Bns.start_link(session: session, blid: "bbg")
```

### On AtomVM (ZenohexPico)

ZenohexPico 0.1.0-alpha.5 cannot report its own ZID, so choose the ZID
yourself with `Bns.Zid.new/0` and pass it both to the session and to bns:

```elixir
zid = Bns.Zid.new()
{:ok, config} = ZenohexPico.Config.default()
{:ok, config} = ZenohexPico.Config.insert(config, :mode, "client")
{:ok, config} = ZenohexPico.Config.insert(config, :connect, "tcp/192.168.10.110:7447")
{:ok, config} = ZenohexPico.Config.insert(config, :session_zid, zid)
{:ok, session} = ZenohexPico.Session.open(config)

{:ok, _pid} = Bns.start_link(session: session, zid: zid, blid: "cores3")
```

`Bns.Zid.new/0` makes a random ZID that also works around a UUID parsing bug in
zenoh-pico 1.10.2. Once ZenohexPico has `Session.info/1`, `:zid` will no longer
be needed.

### Under a supervisor

When a process of your application opens and holds the session, put bns after
it under a `one_for_all` supervisor and give `:session` (and `:zid`) as
`{M, F, A}`. bns calls it when it starts, so after a restart it gets the new
session. AtomVM's `supervisor` has no `rest_for_one`, hence `one_for_all`.

```elixir
children = [
  MyApp.ZenohSession,
  {Bns,
   session: {MyApp.ZenohSession, :session, []},
   zid: {MyApp.ZenohSession, :zid, []},   # ZenohexPico only
   blid: "cores3"}
]

Supervisor.start_link(children, strategy: :one_for_all)
```

### Lookups

```elixir
Bns.buid_of("cores3")   #=> {:ok, "386066b2-b972-5297-8d92-81cd5464fe35"}
Bns.blid_of("386066b2-b972-5297-8d92-81cd5464fe35")   #=> {:ok, "cores3"}
Bns.list()              #=> {:ok, [{"bbg", "99bab688-…"}, {"cores3", "386066b2-…"}]}
Bns.buid_of("nobody")   #=> {:error, :not_found}

Bns.buid_of("cores3", fresh: true)   # skip the cache
Bns.status()            #=> :registered
Bns.self_buid()         #=> {:ok, "99bab688-1f10-559b-808d-b9806028cb68"}
```

Use `fresh: true` when the BEAM you found does not answer. A BEAM started
without `:blid` only looks names up.

`{:error, :not_found}` means that no live BEAM holds the name.
`{:error, :no_router}` means that no router answered, so bns cannot tell;
treat it as a failure to look up, not as "not found".

### Status

| Status | Meaning |
| --- | --- |
| `:lookup_only` | Started without `:blid`. |
| `:connecting` | Claiming the name. |
| `:registered` | This BEAM held the name at its last check. |
| `:disconnected` | This session is not connected to a router. |
| `{:conflict, {:name_taken, buid}}` | Another live BEAM holds the name. bns keeps retrying. |
| `{:conflict, :duplicate_buid}` | Another live session uses the same buid. |
| `{:error, reason}` | Something else went wrong. |

A conflict does not stop bns or your application.

The status is the result of the last check. If the storage loses the record
(zenohd restarted, for example), it stays `:registered` until the next check
puts the record again.

### Options of `Bns.start_link/1`

| Option | Default | Meaning |
| --- | --- | --- |
| `:session` | (required) | The Zenoh session, or `{M, F, A}` that returns it. |
| `:blid` | none | The name to claim. |
| `:zid` | from the session | The session's ZID, or `{M, F, A}` that returns it. Required on ZenohexPico when `:blid` is given. |
| `:zenoh` | by VM | `Zenohex` or `ZenohexPico`. ZenohexPico on AtomVM, Zenohex otherwise. |
| `:buid` | generated | Use this buid as is. |
| `:instance` | `""` | Tells apart several BEAMs on one device. |
| `:device_seed` | detected | The device-specific value the buid is made from. |
| `:name` | `Bns` | Registered name of the server. Pass it as `:server` to lookups. |
| `:timeout` | 1000 | Timeout of each Zenoh get (ms). |
| `:cache_ttl` | 30000 | Lifetime of the lookup cache (ms). |
| `:check_interval` | 60000 | Interval of checks while registered (ms). |
| `:retry_interval` | 5000 | Interval of checks otherwise (ms). |
| `:settle` | 500 | Wait after a put before checking the result (ms). |

## Zenoh layer (`Bns.Zenoh`)

`Bns.Zenoh` hides the differences between Zenohex and ZenohexPico, and is a
public API that other libraries may use. The first argument is `Zenohex` or
`ZenohexPico` (`Bns.Zenoh.default_impl/0` picks one by VM).

| Function | Zenohex | ZenohexPico |
| --- | --- | --- |
| `put(impl, session, key, payload)` | yes | yes |
| `get(impl, session, selector, timeout)` | yes | yes |
| `delete(impl, session, key)` | yes | `{:error, :unsupported}` |
| `zid(impl, session)` | yes | `{:error, :unsupported}` |
| `watch(impl, session, key_expr, pid, opts)` | subscriber | polling with get |
| `unwatch(ref)` | yes | yes |
| `set_poll_interval(ref, ms)` | does nothing | yes |

`get/4` gives `{:ok, [%{key_expr: k, payload: p, timestamp: t}]}` with only
the `:put` replies, and `{:ok, []}` when nobody answers, on both libraries.

`watch/5` tells `pid` the current values under `key_expr` once, then each
newer value, as `{:zenoh_watch, ref, %{key_expr: k, payload: p, timestamp: t}}`.
The same value is not told twice; values in between may be skipped; deletions
are not told. It stops on `unwatch/1` or when `pid` exits. On ZenohexPico,
`:poll_interval_ms` (1000, from the end of one get to the start of the next)
and `:poll_get_timeout_ms` (500) set the polling.

```elixir
{:ok, ref} = Bns.Zenoh.watch(ZenohexPico, session, "app/inbox/**", self())

receive do
  {:zenoh_watch, ^ref, %{key_expr: key, payload: payload}} -> {key, payload}
end
```

## How the buid is made

`buid = uuid_v5(namespace, device_seed <> "/" <> instance)`, where the
namespace is `uuid_v5(NAMESPACE_URL, "https://github.com/biyooon-ex/bns")`.

| Environment | device_seed | Checked on |
| --- | --- | --- |
| AtomVM (ESP32) | eFuse MAC address (`:esp.get_default_mac/0`) | M5Stack CoreS3 |
| Nerves | `Nerves.Runtime.serial_number/0` | BeagleBone Green |
| macOS | IOPlatformUUID (`ioreg`) | Mac |
| Linux | `/etc/machine-id` | not checked |

## Notes for ESP32

zenoh-pico 1.10.2 on ESP32 stops sending keep-alives while it waits for data,
so the router drops the session about 10 s after each get. Until the upstream
fix (zenoh-pico PR #1361) is released, use an AtomVM firmware built with the
patched zenoh-pico. See
[experiments/atomvm_patched_fw](https://github.com/biyooon-ex/bns/tree/main/experiments/atomvm_patched_fw/).
`Bns.Zenoh.watch/5` on ZenohexPico polls with get, so it needs that firmware
too.

zenoh-pico also limits the size of one value it can receive: `FRAG_MAX_SIZE`,
4096 bytes by default, of which about 3,900 bytes are left for the value. A
larger value is not received at all, and the get gives no error: on
ZenohexPico, `Bns.Zenoh.get/4` gives `{:ok, []}` and `watch/5` tells nothing.
This matters to bns itself: the router's answer to the liveness get
(`@/*/router`) lists every session connected to the router, about 180 bytes
each, so with the default limit an ESP32 cannot read it once about 19 sessions
(of any application, not only bns) are connected. It then sees
`{:error, :no_router}` and the status `:disconnected`. To raise the limit,
build the firmware with a larger `FRAG_MAX_SIZE` (a CMake option of
zenoh-pico, for example `-DFRAG_MAX_SIZE=8192`). The buffer is allocated once,
on the first fragmented message, and kept while the session is open.

## Development

```sh
mix deps.get
mix test
```

The test helper starts its own zenohd on `127.0.0.1:17460` if `zenohd` is on
the `PATH`; otherwise the integration tests are skipped. CI installs zenohd
1.10.2 and sets `BNS_REQUIRE_ZENOHD=1`, which makes a missing zenohd an error.

Changes between versions are in [CHANGELOG.md](CHANGELOG.md).
Design notes (in Japanese) are in [docs/design_notes.md](https://github.com/biyooon-ex/bns/blob/main/docs/design_notes.md).
Hardware checks are in [experiments/](https://github.com/biyooon-ex/bns/tree/main/experiments/).

## License

Apache License 2.0. See [LICENSE](https://github.com/biyooon-ex/bns/blob/main/LICENSE).

---

# bns — Biyooon Name System（日本語）

bns は、[Zenoh](https://zenoh.io/) の上で BEAM に人が読める名前を付ける
ライブラリです。手本は mDNS / DNS-SD です。BEAM が `"cores3"` のような名前を
名乗り、同じ Zenoh のネットワークにいるほかの BEAM がそれを引きます。必要な
サーバーは `zenohd` だけで、bns 専用の常駐プロセスはありません。

BEAM（Mac、Linux、Nerves）では
[Zenohex](https://github.com/biyooon-ex/zenohex) を、AtomVM（ESP32）では
[ZenohexPico](https://github.com/biyooon-ex/zenohex_pico) を使って動きます。

> **状況**: 開発の初期段階です（0.2.2）。API は変わることが
> あります。

## 用語

| 用語 | 意味 |
| --- | --- |
| **blid** | BEAM が名乗る名前。`[a-zA-Z0-9_-]` で 1〜63 文字。UUID の形の文字列は使えないので、`Bns.uuid?/1` で buid と blid を見分けられる。 |
| **buid** | 機器ごとに決まる UUID。機器固有の値から作る（後述）。再起動しても変わらない。 |
| **ZID** | Zenoh のセッションの ID。セッションを開くたびに変わる。 |

## 仕組み

- 名前を名乗る BEAM は、zenohd の storage にレコード
  `bns/v1/name/<blid>/<buid>` を書きます。値にはセッションの ZID が入ります。
- レコードが有効なのは、その ZID がルーターにつながっている間だけです。bns は
  ルーターの管理用のキー空間（`@/*/router`）を読んで、生きている ZID を調べ
  ます。いなくなった BEAM のレコードは storage に残りますが、無視されます。
- 生きている 2 つの BEAM が同じ名前を名乗ったら、先に名乗ったほうが持ちます。
  もう一方は `{:conflict, {:name_taken, buid}}` になり、裏で名乗り直しを続ける
  ので、持ち主がいなくなれば名前を引き継ぎます。
- すぐに起動し直した BEAM（前のセッションの lease、約 10 秒が切れる前）は、
  名前を失いません。
- 引くときは Zenoh の get でレコードを読みます。結果は 30 秒キャッシュします。
  変更の通知はありません。
- 名前を持っている BEAM は、`check_interval`（既定 60 秒）ごとに自分の
  レコードがあるかを確かめ、無ければ書き直します。

### zenohd を再起動したあと

storage がメモリなら、zenohd を再起動すると名前のレコードはすべて消えます。
セッションが自分でつながり直した BEAM は、ZID も変わらないので気づかず、
次の確認（最大で `check_interval`、既定 60 秒後）でレコードを書き直します。
それまでは、ほかの BEAM がその名前を引くと `{:error, :not_found}` になり、
いないように見えます。早く戻したいときは、`:check_interval` を短くして bns を
起動してください。確認 1 回の費用は Zenoh の get 2 本です（ESP32 では get 1 回に
約 100 ms かかり、その間スケジューラを塞ぐので、長めのままにしてください）。

## 必要なもの

- zenohd 1.10.x。`bns/**` の storage と、読める管理用のキー空間が要ります。

  ```json5
  {
    mode: "router",
    listen: { endpoints: ["tcp/0.0.0.0:7447"] },
    adminspace: { enabled: true, permissions: { read: true, write: false } },
    plugins: {
      storage_manager: {
        storages: { bns: { key_expr: "bns/**", volume: "memory" } },
      },
    },
  }
  ```

- Elixir 1.20 / OTP 29（開発で使っている版）。
- Zenohex（`~> 0.9`、0.10.2 で確認）か ZenohexPico（`0.1.0-alpha.5`）の
  どちらか。bns は両方を optional にしているので、アプリが使うほうを足します。

## 入れ方

```elixir
def deps do
  [
    {:bns, "~> 0.2.2"},
    # BEAM（Mac、Linux、Nerves）では
    {:zenohex, "~> 0.10"}
    # AtomVM（ESP32）では
    # {:zenohex_pico, "== 0.1.0-alpha.5"}
  ]
end
```

開発機で ZenohexPico を compile するときは `ZENOHEX_PICO_AUTO_GIT_CLONE=1` を
付けます。付けないと、zenoh-pico を取ってくるかを聞き返されて止まります。

## 使い方

bns は Zenoh のセッションを開きません。アプリがセッションを開き、下の例のように
同じプロセスから bns を起動するか、セッションを持つプロセスの後ろに Supervisor の
子として bns を置きます（「Supervisor の下で」を見てください）。どちらの場合も、
セッションを開き直せば、bns も新しいセッションで起動し直されます。

### BEAM（Zenohex）

```elixir
{:ok, session} =
  Zenohex.Session.open(
    ~s({mode: "client", connect: {endpoints: ["tcp/192.168.10.110:7447"]}})
  )

{:ok, _pid} = Bns.start_link(session: session, blid: "bbg")
```

### AtomVM（ZenohexPico）

ZenohexPico 0.1.0-alpha.5 は自分の ZID を返せないので、ZID を `Bns.Zid.new/0`
で決めて、セッションと bns の両方に渡します。

```elixir
zid = Bns.Zid.new()
{:ok, config} = ZenohexPico.Config.default()
{:ok, config} = ZenohexPico.Config.insert(config, :mode, "client")
{:ok, config} = ZenohexPico.Config.insert(config, :connect, "tcp/192.168.10.110:7447")
{:ok, config} = ZenohexPico.Config.insert(config, :session_zid, zid)
{:ok, session} = ZenohexPico.Session.open(config)

{:ok, _pid} = Bns.start_link(session: session, zid: zid, blid: "cores3")
```

`Bns.Zid.new/0` は乱数の ZID を作ります。zenoh-pico 1.10.2 の UUID の読み違いも
避けられる形にしてあります。ZenohexPico に `Session.info/1` が入れば、`:zid` は
要らなくなります。

### Supervisor の下で

アプリのプロセスがセッションを開いて持つときは、そのプロセスの後ろに bns を置いて
`one_for_all` の Supervisor で起動し、`:session`（と `:zid`）を `{M, F, A}` で
渡します。bns は起動のたびにそれを呼ぶので、起動し直したときは新しいセッションを
使います。AtomVM の `supervisor` には `rest_for_one` が無いので `one_for_all`
にしています。

```elixir
children = [
  MyApp.ZenohSession,
  {Bns,
   session: {MyApp.ZenohSession, :session, []},
   zid: {MyApp.ZenohSession, :zid, []},   # ZenohexPico のときだけ
   blid: "cores3"}
]

Supervisor.start_link(children, strategy: :one_for_all)
```

### 名前を引く

```elixir
Bns.buid_of("cores3")   #=> {:ok, "386066b2-b972-5297-8d92-81cd5464fe35"}
Bns.blid_of("386066b2-b972-5297-8d92-81cd5464fe35")   #=> {:ok, "cores3"}
Bns.list()              #=> {:ok, [{"bbg", "99bab688-…"}, {"cores3", "386066b2-…"}]}
Bns.buid_of("nobody")   #=> {:error, :not_found}

Bns.buid_of("cores3", fresh: true)   # キャッシュを使わない
Bns.status()            #=> :registered
Bns.self_buid()         #=> {:ok, "99bab688-1f10-559b-808d-b9806028cb68"}
```

引いた相手が応えないときは `fresh: true` を使います。`:blid` を付けずに起動した
BEAM は、名前を引くだけです。

`{:error, :not_found}` は、その名前を持つ生きた BEAM がいないことを表します。
`{:error, :no_router}` は、ルーターが答えず判断できなかったことを表します。
「見つからない」ではなく、引くのに失敗したものとして扱ってください。

### 状態

| 状態 | 意味 |
| --- | --- |
| `:lookup_only` | `:blid` なしで起動した。 |
| `:connecting` | 名乗っている途中。 |
| `:registered` | 前の確認の時点で、この BEAM が名前を持っていた。 |
| `:disconnected` | このセッションがルーターにつながっていない。 |
| `{:conflict, {:name_taken, buid}}` | 生きているほかの BEAM が名前を持っている。名乗り直しを続ける。 |
| `{:conflict, :duplicate_buid}` | 同じ buid の生きているセッションがほかにある。 |
| `{:error, reason}` | そのほかの失敗。 |

名前を取り合って負けても、bns もアプリも止まりません。

状態は前の確認の結果です。storage からレコードが消えても（zenohd の再起動など）、
次の確認でレコードを書き直すまでは `:registered` のままです。

### `Bns.start_link/1` の指定

| 指定 | 既定 | 意味 |
| --- | --- | --- |
| `:session` | （必須） | Zenoh のセッション、またはそれを返す `{M, F, A}`。 |
| `:blid` | なし | 名乗る名前。 |
| `:zid` | セッションから取る | セッションの ZID、またはそれを返す `{M, F, A}`。ZenohexPico で `:blid` を付けるときは必須。 |
| `:zenoh` | VM で決まる | `Zenohex` か `ZenohexPico`。AtomVM では ZenohexPico、それ以外では Zenohex。 |
| `:buid` | 作る | この buid をそのまま使う。 |
| `:instance` | `""` | 1 台で複数の BEAM を動かすときに区別する。 |
| `:device_seed` | 調べる | buid の元になる機器固有の値。 |
| `:name` | `Bns` | サーバーの登録名。引くときは `:server` に渡す。 |
| `:timeout` | 1000 | Zenoh の get 1 回の時間切れ（ms）。 |
| `:cache_ttl` | 30000 | 引いた結果のキャッシュの寿命（ms）。 |
| `:check_interval` | 60000 | 名前を持っている間の確認の間隔（ms）。 |
| `:retry_interval` | 5000 | それ以外のときの確認の間隔（ms）。 |
| `:settle` | 500 | 書いてから結果を確かめるまでの待ち（ms）。 |

## Zenoh の層（`Bns.Zenoh`）

`Bns.Zenoh` は Zenohex と ZenohexPico の違いを隠す層で、ほかのライブラリからも
使える公開の API です。最初の引数は `Zenohex` か `ZenohexPico` です
（`Bns.Zenoh.default_impl/0` が VM で選びます）。

| 関数 | Zenohex | ZenohexPico |
| --- | --- | --- |
| `put(impl, session, key, payload)` | 使える | 使える |
| `get(impl, session, selector, timeout)` | 使える | 使える |
| `delete(impl, session, key)` | 使える | `{:error, :unsupported}` |
| `zid(impl, session)` | 使える | `{:error, :unsupported}` |
| `watch(impl, session, key_expr, pid, opts)` | subscriber | get でポーリング |
| `unwatch(ref)` | 使える | 使える |
| `set_poll_interval(ref, ms)` | 何もしない | 使える |

`get/4` は、どちらのライブラリでも `:put` の返答だけを
`{:ok, [%{key_expr: k, payload: p, timestamp: t}]}` で返し、誰も答えなければ
`{:ok, []}` を返します。

`watch/5` は、`key_expr` に当たる今の値を一度、その後は新しい値を、
`{:zenoh_watch, ref, %{key_expr: k, payload: p, timestamp: t}}` で `pid` に
知らせます。同じ値は二度知らせません。間の値は抜けることがあります。delete は
知らせません。`unwatch/1` を呼ぶか、`pid` のプロセスが終わると止まります。
ZenohexPico では `:poll_interval_ms`（1000。前の get が終わってから次の get を
始めるまで）と `:poll_get_timeout_ms`（500）でポーリングを決めます。

```elixir
{:ok, ref} = Bns.Zenoh.watch(ZenohexPico, session, "app/inbox/**", self())

receive do
  {:zenoh_watch, ^ref, %{key_expr: key, payload: payload}} -> {key, payload}
end
```

## buid の作り方

`buid = uuid_v5(名前空間, device_seed <> "/" <> instance)` です。名前空間は
`uuid_v5(NAMESPACE_URL, "https://github.com/biyooon-ex/bns")` です。

| 環境 | device_seed | 確かめた機器 |
| --- | --- | --- |
| AtomVM（ESP32） | eFuse の MAC アドレス（`:esp.get_default_mac/0`） | M5Stack CoreS3 |
| Nerves | `Nerves.Runtime.serial_number/0` | BeagleBone Green |
| macOS | IOPlatformUUID（`ioreg`） | Mac |
| Linux | `/etc/machine-id` | 未確認 |

## ESP32 での注意

ESP32 の zenoh-pico 1.10.2 は、データを待つ間 keep-alive を送らなくなるため、
get のたびに約 10 秒後にルーターからセッションを切られます。上流の修正
（zenoh-pico の PR #1361）が出るまでは、修正を当てた zenoh-pico でビルドした
AtomVM のファームウェアを使ってください。作り方は
[experiments/atomvm_patched_fw](https://github.com/biyooon-ex/bns/tree/main/experiments/atomvm_patched_fw/) にあります。
ZenohexPico での `Bns.Zenoh.watch/5` は get でポーリングするので、このファーム
ウェアが必要です。

zenoh-pico には、1 つの値として受け取れる大きさの上限もあります
（`FRAG_MAX_SIZE`、既定 4096 バイトで、値に使えるのは約 3,900 バイト）。超えた値は
受け取られず、get はエラーにもなりません。ZenohexPico では `Bns.Zenoh.get/4` が
`{:ok, []}` を返し、`watch/5` は何も知らせません。これは bns 自身にも関わります。
生存確認の get（`@/*/router`）へのルーターの答えには、ルーターにつながっている
すべてのセッション（bns 以外のアプリのものも含む）が 1 つ約 180 バイトで並ぶ
ので、既定の上限では、約 19 セッションを超えると ESP32 はこれを読めず、
`{:error, :no_router}` と状態 `:disconnected` になります。上限を上げるには、
ファームウェアを大きな `FRAG_MAX_SIZE`（zenoh-pico の CMake の指定。例えば
`-DFRAG_MAX_SIZE=8192`）でビルドしてください。このバッファは、分割された値を
最初に受け取ったときに 1 回だけ確保され、セッションが開いている間保持されます。

## 開発

```sh
mix deps.get
mix test
```

`zenohd` が `PATH` にあれば、テストは自分用の zenohd を `127.0.0.1:17460` で
起動します。無ければ結合テストは飛ばされます。CI は zenohd 1.10.2 を入れ、
`BNS_REQUIRE_ZENOHD=1` を付けて、zenohd が無いときは失敗にしています。

版ごとの変更は [CHANGELOG.md](CHANGELOG.md)（英語）にあります。
設計メモは [docs/design_notes.md](https://github.com/biyooon-ex/bns/blob/main/docs/design_notes.md) に、実機での確認は
[experiments/](https://github.com/biyooon-ex/bns/tree/main/experiments/) にあります。

## ライセンス

Apache License 2.0 です。[LICENSE](https://github.com/biyooon-ex/bns/blob/main/LICENSE) を見てください。
