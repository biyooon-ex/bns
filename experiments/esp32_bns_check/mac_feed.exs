# Mac から ESP32 の watch（Esp32BnsCheck.Inbox）に値を書く。リポジトリの根から:
#
#   cd ~/git/bns && mix run experiments/esp32_bns_check/mac_feed.exs <命令> [引数]
#
#   msg <文字列>        bns/check/inbox/msg に書く
#   burst <n> <ms>      bns/check/inbox/msg に 1..n を ms 間隔で書く（間の値が抜けるのを見る）
#   interval <ms>       ESP32 のポーリングの間隔を変える（set_poll_interval/2）
#   kill                ESP32 のセッションを持つプロセスを kill する（one_for_all の確認）
#   delete <名前>       bns/check/inbox/<名前> を消す（watch は知らせないはず）
#   watch               Mac でも bns/check/inbox/** を watch して出し続ける（Zenohex）

router = "tcp/127.0.0.1:7447"
prefix = "bns/check/inbox"

{:ok, session} =
  Zenohex.Session.open(
    ~s({mode: "client", connect: {endpoints: ["#{router}"]}, scouting: {multicast: {enabled: false}}})
  )

put = fn key, value ->
  :ok = Bns.Zenoh.put(Zenohex, session, "#{prefix}/#{key}", value)
  IO.puts("put #{prefix}/#{key} = #{inspect(value)}")
end

case System.argv() do
  ["msg", text] ->
    put.("msg", text)

  ["burst", n, ms] ->
    for i <- 1..String.to_integer(n) do
      put.("msg", Integer.to_string(i))
      Process.sleep(String.to_integer(ms))
    end

  ["interval", ms] ->
    put.("interval", ms)

  ["kill"] ->
    put.("kill", Integer.to_string(System.system_time(:millisecond)))

  ["delete", name] ->
    :ok = Bns.Zenoh.delete(Zenohex, session, "#{prefix}/#{name}")
    IO.puts("deleted #{prefix}/#{name}")

  ["watch"] ->
    {:ok, ref} = Bns.Zenoh.watch(Zenohex, session, "#{prefix}/**", self())
    IO.puts("watching #{prefix}/** (Ctrl-C 2 回で止める)")

    loop = fn loop ->
      receive do
        {:zenoh_watch, ^ref, %{key_expr: k, payload: p, timestamp: t}} ->
          IO.puts("#{k} = #{inspect(p)}  #{t}")
          loop.(loop)
      end
    end

    loop.(loop)

  _ ->
    IO.puts("usage: msg <text> | burst <n> <ms> | interval <ms> | kill | delete <name> | watch")
end

# put が zenohd に届くまで待ってから閉じる。
Process.sleep(200)
Zenohex.Session.close(session)
