# Mac 側の bns のノード（Zenohex）。リポジトリの根から動かす:
#
#   cd ~/git/bns && mix run experiments/esp32_bns_check/mac_node.exs [blid]
#
# blid を省くと "mac"。ESP32 と同じ名前（cores3）を渡すと、名前の取り合いを
# 見られる。10 秒ごとに状態と名前の一覧を出す。Ctrl-C 2 回で止める。

blid = List.first(System.argv(), "mac")
router = "tcp/127.0.0.1:7447"

{:ok, session} =
  Zenohex.Session.open(
    ~s({mode: "client", connect: {endpoints: ["#{router}"]}, scouting: {multicast: {enabled: false}}})
  )

{:ok, _pid} = Bns.start_link(session: session, blid: blid)
{:ok, buid} = Bns.self_buid()
{:ok, zid} = Bns.Zenoh.zid(Zenohex, session)
IO.puts("=== bns mac node: blid #{blid}, buid #{buid}, zid #{zid} (router #{router}) ===")

report = fn report, t0 ->
  Process.sleep(10_000)
  IO.puts("--- #{div(System.monotonic_time(:millisecond) - t0, 1000)} s ---")
  IO.puts("status: #{inspect(Bns.status())}")
  IO.puts("list: #{inspect(Bns.list(fresh: true))}")
  IO.puts("buid_of cores3: #{inspect(Bns.buid_of("cores3"))}")
  report.(report, t0)
end

report.(report, System.monotonic_time(:millisecond))
