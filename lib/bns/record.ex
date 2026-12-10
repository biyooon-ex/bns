defmodule Bns.Record do
  @moduledoc """
  Keys and values of bns records stored in Zenoh.

  A key has the form `bns/v1/<type>/<name>/<buid>` (design notes, decision 6).
  The last element is always the buid of the writer. The only type in the
  first version is `name` (decision 10), so the record that gives a BEAM its
  name is `bns/v1/name/<blid>/<buid>`.

  The value is JSON (decision 5). It holds the ZID of the writer's Zenoh
  session, which is used to check that the writer is alive (decision 11):

      {"zid":"efcdab8967452301efcdab8967452301"}

  Unknown fields in a value are ignored when decoding, so that later versions
  can add fields.

  This module must run on AtomVM, so it uses only `:binary`, `JSON` and binary
  pattern matching (AtomVM has no `String` module and no `Regex`).
  """

  @prefix "bns/v1"
  @max_name_length 63

  @typedoc "A name or a type name: `[a-zA-Z0-9_-]`, 1 to 63 bytes, not a UUID (decision 7)."
  @type name :: binary()

  @typedoc "A buid: a UUID in lowercase with hyphens, 36 characters (decision 6)."
  @type buid :: binary()

  @type value :: %{zid: binary()}

  @doc """
  Returns true if `name` can be used as a name or a type name.

  A name that has the form of a UUID is not allowed (decision 7, added by
  decision 33), so that a string can always be told to be a buid or a blid:
  `uuid?/1` true means a buid.

      iex> Bns.Record.valid_name?("esp32-a_1")
      true
      iex> Bns.Record.valid_name?("a/b")
      false
      iex> Bns.Record.valid_name?("")
      false
      iex> Bns.Record.valid_name?("01234567-89AB-cdef-0123-456789abcdef")
      false
  """
  @spec valid_name?(term()) :: boolean()
  def valid_name?(name) when is_binary(name) and byte_size(name) in 1..@max_name_length,
    do: name_chars?(name) and not uuid?(name)

  def valid_name?(_), do: false

  defp name_chars?(<<>>), do: true

  defp name_chars?(<<c, rest::binary>>)
       when c in ?a..?z or c in ?A..?Z or c in ?0..?9 or c == ?_ or c == ?-,
       do: name_chars?(rest)

  defp name_chars?(_), do: false

  @doc """
  Returns true if `buid` is a UUID in lowercase with hyphens.

      iex> Bns.Record.valid_buid?("01234567-89ab-cdef-0123-456789abcdef")
      true
      iex> Bns.Record.valid_buid?("01234567-89AB-CDEF-0123-456789ABCDEF")
      false
  """
  @spec valid_buid?(term()) :: boolean()
  def valid_buid?(
        <<a::binary-size(8), ?-, b::binary-size(4), ?-, c::binary-size(4), ?-, d::binary-size(4),
          ?-, e::binary-size(12)>>
      ),
      do: lower_hex?(a <> b <> c <> d <> e)

  def valid_buid?(_), do: false

  @doc """
  Returns true if `string` has the form of a UUID: 8-4-4-4-12 hexadecimal
  digits with hyphens, in either case. Any UUID version is accepted.

      iex> Bns.Record.uuid?("01234567-89ab-cdef-0123-456789abcdef")
      true
      iex> Bns.Record.uuid?("01234567-89AB-CDEF-0123-456789ABCDEF")
      true
      iex> Bns.Record.uuid?("0123456789abcdef0123456789abcdef")
      false
      iex> Bns.Record.uuid?("cores3")
      false
  """
  @spec uuid?(term()) :: boolean()
  def uuid?(
        <<a::binary-size(8), ?-, b::binary-size(4), ?-, c::binary-size(4), ?-, d::binary-size(4),
          ?-, e::binary-size(12)>>
      ),
      do: hex?(a <> b <> c <> d <> e)

  def uuid?(_), do: false

  defp hex?(<<>>), do: true
  defp hex?(<<c, rest::binary>>) when c in ?0..?9 or c in ?a..?f or c in ?A..?F, do: hex?(rest)
  defp hex?(_), do: false

  defp lower_hex?(<<>>), do: true
  defp lower_hex?(<<c, rest::binary>>) when c in ?0..?9 or c in ?a..?f, do: lower_hex?(rest)
  defp lower_hex?(_), do: false

  @doc """
  Builds the key of a record.

      iex> Bns.Record.key("name", "esp32a", "01234567-89ab-cdef-0123-456789abcdef")
      {:ok, "bns/v1/name/esp32a/01234567-89ab-cdef-0123-456789abcdef"}
      iex> Bns.Record.key("name", "a/b", "01234567-89ab-cdef-0123-456789abcdef")
      {:error, :invalid_name}
  """
  @spec key(name(), name(), buid()) :: {:ok, binary()} | {:error, atom()}
  def key(type, name, buid) do
    cond do
      not valid_name?(type) -> {:error, :invalid_type}
      not valid_name?(name) -> {:error, :invalid_name}
      not valid_buid?(buid) -> {:error, :invalid_buid}
      true -> {:ok, join([@prefix, type, name, buid])}
    end
  end

  @doc """
  Selector for a forward lookup: every record of `type` named `name`.

      iex> Bns.Record.forward_selector("name", "esp32a")
      {:ok, "bns/v1/name/esp32a/*"}
  """
  @spec forward_selector(name(), name()) :: {:ok, binary()} | {:error, atom()}
  def forward_selector(type, name) do
    cond do
      not valid_name?(type) -> {:error, :invalid_type}
      not valid_name?(name) -> {:error, :invalid_name}
      true -> {:ok, join([@prefix, type, name, "*"])}
    end
  end

  @doc """
  Selector for a reverse lookup: every record of `type` written by `buid`.

      iex> Bns.Record.reverse_selector("name", "01234567-89ab-cdef-0123-456789abcdef")
      {:ok, "bns/v1/name/*/01234567-89ab-cdef-0123-456789abcdef"}
  """
  @spec reverse_selector(name(), buid()) :: {:ok, binary()} | {:error, atom()}
  def reverse_selector(type, buid) do
    cond do
      not valid_name?(type) -> {:error, :invalid_type}
      not valid_buid?(buid) -> {:error, :invalid_buid}
      true -> {:ok, join([@prefix, type, "*", buid])}
    end
  end

  @doc """
  Selector for every record of `type`.

      iex> Bns.Record.list_selector("name")
      {:ok, "bns/v1/name/*/*"}
  """
  @spec list_selector(name()) :: {:ok, binary()} | {:error, atom()}
  def list_selector(type) do
    if valid_name?(type),
      do: {:ok, join([@prefix, type, "*", "*"])},
      else: {:error, :invalid_type}
  end

  @doc """
  Splits a key into its type, name and buid.

  Keys that are not well-formed bns v1 keys give `:error`, so that a reader
  can skip records written by something else.

      iex> Bns.Record.parse_key("bns/v1/name/esp32a/01234567-89ab-cdef-0123-456789abcdef")
      {:ok, {"name", "esp32a", "01234567-89ab-cdef-0123-456789abcdef"}}
      iex> Bns.Record.parse_key("bns/v2/name/esp32a/01234567-89ab-cdef-0123-456789abcdef")
      :error
  """
  @spec parse_key(binary()) :: {:ok, {name(), name(), buid()}} | :error
  def parse_key(key) when is_binary(key) do
    with ["bns", "v1", type, name, buid] <- :binary.split(key, "/", [:global]),
         true <- valid_name?(type) and valid_name?(name) and valid_buid?(buid) do
      {:ok, {type, name, buid}}
    else
      _ -> :error
    end
  end

  def parse_key(_), do: :error

  @doc """
  Encodes the value of a record.

      iex> Bns.Record.encode_value(%{zid: "efcdab8967452301efcdab8967452301"})
      ~s({"zid":"efcdab8967452301efcdab8967452301"})
  """
  @spec encode_value(value()) :: binary()
  def encode_value(%{zid: zid}) when is_binary(zid), do: JSON.encode!(%{"zid" => zid})

  @doc """
  Decodes the value of a record. Unknown fields are ignored.

      iex> Bns.Record.decode_value(~s({"zid":"efcd","future":1}))
      {:ok, %{zid: "efcd"}}
      iex> Bns.Record.decode_value("not json")
      :error
  """
  @spec decode_value(binary()) :: {:ok, value()} | :error
  def decode_value(bin) when is_binary(bin) do
    case JSON.decode(bin) do
      {:ok, %{"zid" => zid}} when is_binary(zid) and zid != "" -> {:ok, %{zid: zid}}
      _ -> :error
    end
  end

  def decode_value(_), do: :error

  defp join(parts), do: Enum.join(parts, "/")
end
