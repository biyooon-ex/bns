# nerves_bns_check

Nerves（BeagleBone Green）の上で、Zenohex を使って bns を動かす確認です。
設計メモ（`docs/design_notes.md`）の決定 28 の表のうち、Nerves の device_seed
（`Nerves.Runtime.serial_number`）がまだ確かめられていないので、それを中心に見ます。

起動すると `NervesBnsCheck.Node` が Mac の zenohd にセッションを開き、名前 `bbg`
を名乗って、10 秒ごとに状態と名前の一覧を Logger（RingLogger）に出します。

## 確かめること

1. 起動時のログで、`atomvm?: false`、`default zenoh: Zenohex`、
   `serial_number` と `device_seed` が同じ値で出るか。
2. 状態が `:registered` になり、Mac のノード（と ESP32）から `bbg` が引けるか。
3. 再起動しても buid が変わらないか（`serial_number` から作るので変わらないはず）。

## 組み合わせ

| もの | 版 |
| --- | --- |
| nerves_system_bbb | 2.30.2（OTP 29.0.6。Mac の OTP 29 と同じ major） |
| zenohex | 0.10.2（arm-unknown-linux-gnueabihf の precompiled NIF） |
| bns | このリポジトリ（`{:bns, path: "../.."}`） |

- eth0 は `192.168.10.7` の固定。
- 接続先は `tcp/192.168.10.110:7447`、名前は `bbg`（[config/target.exs](config/target.exs)
  の `config :nerves_bns_check`）。
- ssh の鍵は `~/.ssh/id_nerves_*.pub`（`~/git/nerves_zenohd` と同じ）。

## 手順

### 1. zenohd（ターミナル 1）

```sh
zenohd -c ~/git/bns/experiments/esp32_bns_check/zenohd_bns.json5
```

### 2. ファームウェアを作って書き込む（ターミナル 2）

```sh
cd ~/git/bns/experiments/nerves_bns_check
export MIX_TARGET=bbb
mix deps.get
mix firmware
```

BBG で Nerves が動いていて ssh で入れるなら、ネットワーク越しに書き込みます。

```sh
mix upload 192.168.10.7
```

入れないときは microSD に焼いて、そこから起動します。

```sh
mix burn
```

### 3. ログを見る（ターミナル 2）

```sh
ssh -i ~/.ssh/id_nerves_ed25519 192.168.10.7
```

IEx で次を打ちます。

```elixir
RingLogger.attach
NervesBnsCheck.seed
NervesBnsCheck.report
```

起動時のログは `RingLogger.next` で、さかのぼって見られます。

### 4. Mac のノード（ターミナル 3、任意）

```sh
cd ~/git/bns && mix run ~/git/bns/experiments/esp32_bns_check/mac_node.exs
```

`list` に `bbg` が出るかを見ます。

## 結果

2026-12-10 に実行した。詳しくは設計メモ（`docs/design_notes.md`）の 7.6。

- `serial_number` と `device_seed` は同じ `"BBG121012437"`。buid は
  `99bab688-1f10-559b-808d-b9806028cb68` で、再起動しても変わらなかった。
- `atomvm?: false`、既定の実装は `Zenohex`。
- 13 秒で `:registered`。`list` に `bbg` と ESP32 の `cores3` が出た。
- `list(fresh: true)` は 10 ms。
