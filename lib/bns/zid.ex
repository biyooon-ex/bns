defmodule Bns.Zid do
  @moduledoc """
  Zenoh session IDs (ZIDs).

  ## Two ways of writing the same ZID

  A ZID is 16 bytes. It is written in two ways:

  - **UUID form**, what zenoh-pico (and so ZenohexPico) takes as
    `:session_zid`: the 16 bytes in order, as a lowercase UUID string.
  - **Router form**, what a Rust zenohd shows in its admin space
    (`@/*/router`) and what Zenohex returns: the bytes in reverse order, in
    lowercase hex, with leading zeros dropped.

  For example, the UUID `01234567-89ab-cdef-0123-456789abcdef` appears on the
  router as `efcdab8967452301efcdab8967452301` (design notes 2.3).

  bns writes the router form into records (design notes, section 7), so that
  checking whether a writer is alive is a plain string comparison against the
  router's session list.

  ## Random ZIDs for ZenohexPico

  `new/0` makes a random ZID in UUID form for an application to pass as
  `:session_zid` (decision 18). It clears the high 4 bits of byte 9 (counting
  from 0). zenoh-pico up to 1.10.2 misreads that byte of a UUID string
  (eclipse-zenoh/zenoh-pico#1229): it keeps only the low hex digit. With the
  high digit already 0, the router sees the same ZID whether or not the
  zenoh-pico in use has the fix.

  This module must run on AtomVM: it uses only `:binary`, `:crypto`, `Base`
  and binary pattern matching.
  """

  import Bitwise

  @doc """
  Makes a random ZID in UUID form, with the high 4 bits of byte 9 cleared.
  """
  @spec new() :: binary()
  def new do
    <<head::binary-size(9), b9, tail::binary-size(6)>> = :crypto.strong_rand_bytes(16)
    uuid_from_bytes(<<head::binary, b9 &&& 0x0F, tail::binary>>)
  end

  @doc """
  Writes 16 bytes as a lowercase UUID string.

      iex> Bns.Zid.uuid_from_bytes(<<0x01, 0x23, 0x45, 0x67, 0x89, 0xAB, 0xCD, 0xEF, 0x01, 0x23, 0x45, 0x67, 0x89, 0xAB, 0xCD, 0xEF>>)
      "01234567-89ab-cdef-0123-456789abcdef"
  """
  @spec uuid_from_bytes(<<_::128>>) :: binary()
  def uuid_from_bytes(
        <<a::binary-size(4), b::binary-size(2), c::binary-size(2), d::binary-size(2),
          e::binary-size(6)>>
      ) do
    [a, b, c, d, e] |> Enum.map(&hex/1) |> Enum.join("-")
  end

  @doc """
  Reads a UUID string (either case) into 16 bytes.

      iex> Bns.Zid.uuid_to_bytes("01234567-89ab-cdef-0123-456789abcdef")
      {:ok, <<0x01, 0x23, 0x45, 0x67, 0x89, 0xAB, 0xCD, 0xEF, 0x01, 0x23, 0x45, 0x67, 0x89, 0xAB, 0xCD, 0xEF>>}
      iex> Bns.Zid.uuid_to_bytes("0123456789abcdef0123456789abcdef")
      :error
  """
  @spec uuid_to_bytes(binary()) :: {:ok, <<_::128>>} | :error
  def uuid_to_bytes(
        <<a::binary-size(8), ?-, b::binary-size(4), ?-, c::binary-size(4), ?-, d::binary-size(4),
          ?-, e::binary-size(12)>>
      ) do
    case Base.decode16(a <> b <> c <> d <> e, case: :mixed) do
      {:ok, bytes} -> {:ok, bytes}
      :error -> :error
    end
  end

  def uuid_to_bytes(_), do: :error

  @doc """
  Writes 16 bytes in router form.

      iex> Bns.Zid.router_form(<<0x01, 0x23, 0x45, 0x67, 0x89, 0xAB, 0xCD, 0xEF, 0x01, 0x23, 0x45, 0x67, 0x89, 0xAB, 0xCD, 0xEF>>)
      "efcdab8967452301efcdab8967452301"
      iex> Bns.Zid.router_form(<<0x12, 0x34, 0::112>>)
      "3412"
  """
  @spec router_form(<<_::128>>) :: binary()
  def router_form(<<_::128>> = bytes) do
    bytes
    |> reverse_bytes(<<>>)
    |> hex()
    |> drop_leading_zeros()
  end

  # AtomVM has no :binary.bin_to_list/1, so reverse by hand.
  defp reverse_bytes(<<b, rest::binary>>, acc), do: reverse_bytes(rest, <<b, acc::binary>>)
  defp reverse_bytes(<<>>, acc), do: acc

  @doc """
  Converts a UUID-form ZID into router form.

      iex> Bns.Zid.uuid_to_router_form("01234567-89ab-cdef-0123-456789abcdef")
      {:ok, "efcdab8967452301efcdab8967452301"}
  """
  @spec uuid_to_router_form(binary()) :: {:ok, binary()} | :error
  def uuid_to_router_form(uuid) do
    with {:ok, bytes} <- uuid_to_bytes(uuid), do: {:ok, router_form(bytes)}
  end

  defp hex(bin), do: Base.encode16(bin, case: :lower)

  defp drop_leading_zeros(<<?0, rest::binary>>) when rest != <<>>, do: drop_leading_zeros(rest)
  defp drop_leading_zeros(hex), do: hex
end
