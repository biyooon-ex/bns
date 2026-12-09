defmodule Esp32ZidCheck do
  @moduledoc """
  bns の設計メモ（docs/design_notes.md）2.3 の確認を、ESP32（M5Stack CoreS3、
  AtomVM + zenohex_pico）で行う。結果はすべてシリアルに出す。

  セッションは「open が ok を返し、続けて `@/*/router` の get が通ったら使える」
  とみなす。リセット直後は open が ok でも使えないことがあった（1 回目の実行）
  ので、使えなければ閉じて `@open_retry_ms` ごとに開き直し、起動からの時間を出す。

  1. ZID A（UUID 文字列のまま）で開く。リセット直後に使えるまでの時間を見る
  2. `@/*/router` の一覧に、zenoh-pico の読み違いを含めた表記で載っているか
  3. 同じ ZID で 2 本目を開き、2 本目と 1 本目がそれぞれ使えるかを見る
  4. Storage に put してから get し、返事のタイムスタンプを見る
  5. 読み違いを打ち消す文字列（`Zid.workaround/1`）で開き、正しい表記で載るか
  6. ZID B（最後のバイトが 00）で開き、先頭の 0 の扱いを見る
  7. ZID A で開き直し、`@watch_interval_ms` ごとに一覧を出し続ける
     （この間にリセットや電源断を試す）

  ## get しないモード（`mix flash_idle`）

  コンパイル時の環境変数 `ZID_CHECK_MODE=idle` で切り替える（`mix flash_idle` が
  設定する）。ZID A で開いて 1 回だけ `@/*/router` を get したあと、
  `@idle_ms` の間 Zenoh の関数を一切呼ばずに待ち、`@idle_report_ms` ごとに経過時間と
  空きメモリだけを出す。そのあと 1 回 get して結果を出し、これを繰り返す。
  get の外で zenoh-pico のタスクが動いていれば keep-alive が送られ、ルーターは
  セッションを閉じないはず（設計メモ 2.3 の 6 回目）。
  """

  alias Esp32ZidCheck.{Net, Zid}

  @zid_a "01234567-89ab-cdef-0123-456789abcdef"
  @zid_b "11223344-5566-7788-99aa-bbccddeeff00"

  @router_selector "@/*/router"
  # 4 で使うキー。ルーターの Storage の対象（bns/**）に入っている必要がある
  @storage_key "bns/check/cores3"
  @storage_selector "bns/check/**"

  @get_timeout_ms 2_000
  @open_retry_ms 1_000
  @watch_interval_ms 10_000

  # get しないモードで、Zenoh の関数を呼ばずに待つ時間と、その間の表示の間隔
  @idle_ms 60_000
  @idle_report_ms 5_000

  # "full"（確認 1〜7）か "idle"（get しないモード）。コンパイル時に決まる
  @mode System.get_env("ZID_CHECK_MODE", "full")

  def start do
    case @mode do
      "idle" -> start_idle()
      _ -> start_full()
    end
  end

  defp start_full do
    t0 = now()
    IO.puts("=== bns ZID check (router #{Net.router()}) ===")
    heap("boot")

    :ok = Net.connect_wifi()
    log(t0, "WiFi ready")

    section("1. open with ZID A #{@zid_a}")
    a = open_usable(@zid_a, t0)

    section("2. is ZID A listed on the router?")
    check_listed(a, Zid.pico_display(@zid_a), "as zenoh-pico misreads it")
    report_listed(a, Zid.expected_display(@zid_a), "as intended")

    section("3. open a second session with the same ZID A")
    a = check_duplicate(a, t0)

    section("4. storage timestamp (put #{@storage_key}, then get)")
    check_storage(a)

    w = Zid.workaround(@zid_a)
    section("5. workaround string #{w} (should look like ZID A as intended)")
    IO.puts("  close A: #{inspect(ZenohexPico.Session.close(a))}")
    s = open_usable(w, t0)
    check_listed(s, Zid.expected_display(@zid_a), "as intended")
    IO.puts("  close: #{inspect(ZenohexPico.Session.close(s))}")

    section("6. ZID B #{@zid_b} (last byte 00)")
    s = open_usable(@zid_b, t0)
    check_listed(s, Zid.pico_display(@zid_b), "as zenoh-pico misreads it")
    IO.puts("  close: #{inspect(ZenohexPico.Session.close(s))}")

    section("7. watch (reopen with ZID A; reset or unplug the board now)")
    IO.puts("  ZID A on router: #{Zid.pico_display(@zid_a)}")
    a = open_usable(@zid_a, t0)
    watch(a, t0)
  end

  # --- open して、使えるかを確かめる ---

  defp open_usable(zid, t0), do: open_usable(zid, t0, 1)

  defp open_usable(zid, t0, try_no) do
    case Net.open(zid) do
      {:ok, session} ->
        case router_get(session) do
          {:ok, _payload, ms} ->
            log(t0, "open ok and usable (try #{try_no}, router get #{ms} ms)")
            session

          {:error, error, ms} ->
            log(
              t0,
              "open ok but UNUSABLE (try #{try_no}): router get #{inspect(error)} in #{ms} ms"
            )

            ZenohexPico.Session.close(session)
            retry(zid, t0, try_no)
        end

      error ->
        log(t0, "open failed (try #{try_no}): #{inspect(error)}")
        retry(zid, t0, try_no)
    end
  end

  defp retry(zid, t0, try_no) do
    :timer.sleep(@open_retry_ms)
    open_usable(zid, t0, try_no + 1)
  end

  # `@/*/router` を get して、最初の返事の JSON を返す
  defp router_get(session) do
    started = now()
    result = ZenohexPico.Session.get(session, @router_selector, @get_timeout_ms)
    ms = now() - started

    case result do
      {:ok, [%ZenohexPico.Sample{payload: payload} | _]} -> {:ok, payload, ms}
      {:ok, []} -> {:error, :no_reply, ms}
      {:ok, [other | _]} -> {:error, other, ms}
      {:error, error} -> {:error, error, ms}
    end
  end

  # --- 2, 5, 6: 一覧に載っているか ---

  defp check_listed(session, display, how) do
    case router_get(session) do
      {:ok, payload, ms} ->
        peers = Zid.peers(payload)
        IO.puts("  router get #{ms} ms, #{byte_size(payload)} bytes, #{length(peers)} sessions")
        for p <- peers, do: IO.puts("    peer #{p}")
        print_listed(peers, display, how)

      {:error, error, ms} ->
        IO.puts("  router get error #{inspect(error)} in #{ms} ms")
    end

    heap("after router get")
  end

  defp report_listed(session, display, how) do
    case router_get(session) do
      {:ok, payload, _ms} -> print_listed(Zid.peers(payload), display, how)
      {:error, error, _ms} -> IO.puts("  router get error #{inspect(error)}")
    end
  end

  defp print_listed(peers, display, how) do
    if display in peers do
      IO.puts("  LISTED #{how}: #{display}")
    else
      IO.puts("  NOT LISTED #{how}: #{display}")
    end
  end

  # --- 3: 同じ ZID の 2 本目 ---

  # 1 本目が使えなくなっていたら開き直したものを返す
  defp check_duplicate(first, t0) do
    case Net.open(@zid_a) do
      {:ok, second} ->
        IO.puts("  second open: ok")
        IO.puts("  second usable: #{usable_text(second)}")
        IO.puts("  first usable:  #{usable_text(first)}")
        IO.puts("  close second: #{inspect(ZenohexPico.Session.close(second))}")

      error ->
        IO.puts("  second open: #{inspect(error)}")
    end

    case router_get(first) do
      {:ok, _, _} ->
        IO.puts("  first still usable after the test")
        first

      {:error, error, _} ->
        IO.puts("  first UNUSABLE after the test (#{inspect(error)}), reopening")
        ZenohexPico.Session.close(first)
        open_usable(@zid_a, t0)
    end
  end

  defp usable_text(session) do
    case router_get(session) do
      {:ok, payload, ms} -> "yes (#{length(Zid.peers(payload))} sessions, #{ms} ms)"
      {:error, error, ms} -> "NO (#{inspect(error)} in #{ms} ms)"
    end
  end

  # --- 4: Storage のタイムスタンプ ---

  defp check_storage(session) do
    IO.puts("  put: #{inspect(ZenohexPico.Session.put(session, @storage_key, "ts check"))}")
    :timer.sleep(300)

    case ZenohexPico.Session.get(session, @storage_selector, @get_timeout_ms) do
      {:ok, []} ->
        IO.puts("  NO REPLY (is bns/** covered by the router's storage?)")

      {:ok, replies} ->
        for reply <- replies do
          case reply do
            %ZenohexPico.Sample{key_expr: key, payload: payload, timestamp: ts} ->
              IO.puts("  #{key} = #{inspect(payload)}: timestamp #{inspect(ts)}")

            other ->
              IO.puts("  reply: #{inspect(other)}")
          end
        end

      error ->
        IO.puts("  get error: #{inspect(error)}")
    end
  end

  # --- 7: 見張り ---

  defp watch(session, t0) do
    display = Zid.pico_display(@zid_a)

    case router_get(session) do
      {:ok, payload, ms} ->
        peers = Zid.peers(payload)

        log(
          t0,
          "watch: #{length(peers)} sessions, #{byte_size(payload)} bytes, " <>
            "self listed: #{display in peers}, get #{ms} ms, #{heap_text()}"
        )

        for p <- peers, do: IO.puts("    peer #{p}")

      {:error, error, ms} ->
        log(t0, "watch: get #{inspect(error)} in #{ms} ms, #{heap_text()}")
    end

    :timer.sleep(@watch_interval_ms)
    watch(session, t0)
  end

  # --- get しないモード ---

  defp start_idle do
    t0 = now()
    IO.puts("=== bns ZID check: idle mode, no get (router #{Net.router()}) ===")
    heap("boot")

    :ok = Net.connect_wifi()
    log(t0, "WiFi ready")

    section("open with ZID A #{@zid_a} (on router: #{Zid.pico_display(@zid_a)})")
    # open_usable は開いた直後に 1 回だけ get する
    session = open_usable(@zid_a, t0)
    idle_cycle(session, t0, 1)
  end

  defp idle_cycle(session, t0, round) do
    section("round #{round}: no Zenoh calls for #{div(@idle_ms, 1000)} s")
    idle_wait(t0, now() + @idle_ms)

    case router_get(session) do
      {:ok, payload, ms} ->
        peers = Zid.peers(payload)

        log(
          t0,
          "get after idle: ok in #{ms} ms, #{length(peers)} sessions, " <>
            "self listed: #{Zid.pico_display(@zid_a) in peers}"
        )

      {:error, error, ms} ->
        log(t0, "get after idle: #{inspect(error)} in #{ms} ms")
    end

    idle_cycle(session, t0, round + 1)
  end

  # Zenoh の関数を呼ばずに、deadline まで @idle_report_ms ごとに表示だけする
  defp idle_wait(t0, deadline) do
    left = deadline - now()

    if left > 0 do
      :timer.sleep(min(left, @idle_report_ms))
      log(t0, "idle, #{heap_text()}")
      idle_wait(t0, deadline)
    end
  end

  # --- 表示 ---

  defp section(title), do: IO.puts("\n--- #{title}")

  defp log(t0, msg), do: IO.puts("[#{now() - t0} ms] #{msg}")

  defp heap(label), do: IO.puts("  heap (#{label}): #{heap_text()}")

  defp heap_text do
    free = :erlang.system_info(:esp32_free_heap_size)
    largest = :erlang.system_info(:esp32_largest_free_block)
    "free #{free} B, largest block #{largest} B"
  end

  defp now, do: :erlang.monotonic_time(:millisecond)
end
