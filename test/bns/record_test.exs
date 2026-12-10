defmodule Bns.RecordTest do
  use ExUnit.Case, async: true
  doctest Bns.Record

  alias Bns.Record

  @buid "01234567-89ab-cdef-0123-456789abcdef"

  describe "valid_name?/1" do
    test "accepts 1 to 63 allowed characters, including leading and trailing hyphens" do
      assert Record.valid_name?("a")
      assert Record.valid_name?(String.duplicate("a", 63))
      assert Record.valid_name?("-a-")
      assert Record.valid_name?("_")
      assert Record.valid_name?("AbC09")
    end

    test "rejects empty, too long, separators, wildcards and non-ASCII" do
      refute Record.valid_name?("")
      refute Record.valid_name?(String.duplicate("a", 64))

      for c <- ["/", "*", "$", "#", "?", ".", "@", ":", " "] do
        refute Record.valid_name?("a" <> c <> "b"), "should reject #{inspect(c)}"
      end

      refute Record.valid_name?("名前")
      refute Record.valid_name?(:atom)
    end

    test "rejects names that have the form of a UUID, in either case (decision 33)" do
      refute Record.valid_name?(@buid)
      refute Record.valid_name?(String.upcase(@buid))
      # One character off the UUID form is an ordinary name.
      assert Record.valid_name?(@buid <> "0")
      assert Record.valid_name?("g1234567-89ab-cdef-0123-456789abcdef")
      assert Record.valid_name?("0123456789abcdef0123456789abcdef")
    end
  end

  test "uuid?/1 accepts both cases and rejects other forms" do
    assert Record.uuid?(@buid)
    assert Record.uuid?("01234567-89AB-cdef-0123-456789ABCDEF")
    refute Record.uuid?(@buid <> "0")
    refute Record.uuid?("01234567-89ab-cdef-0123_456789abcdef")
    refute Record.uuid?("g1234567-89ab-cdef-0123-456789abcdef")
    refute Record.uuid?(nil)
  end

  test "valid_buid?/1 rejects missing hyphens, wrong length and non-hex" do
    refute Record.valid_buid?("0123456789abcdef0123456789abcdef")
    refute Record.valid_buid?(@buid <> "0")
    refute Record.valid_buid?("g1234567-89ab-cdef-0123-456789abcdef")
  end

  test "key and selectors reject invalid parts" do
    assert Record.key("Name!", "a", @buid) == {:error, :invalid_type}
    assert Record.key("name", "a", "x") == {:error, :invalid_buid}
    assert Record.forward_selector("name", "*") == {:error, :invalid_name}
    assert Record.reverse_selector("name", "*") == {:error, :invalid_buid}
    assert Record.list_selector("a/b") == {:error, :invalid_type}
  end

  test "parse_key/1 is the inverse of key/3" do
    {:ok, key} = Record.key("name", "esp32a", @buid)
    assert Record.parse_key(key) == {:ok, {"name", "esp32a", @buid}}
  end

  test "parse_key/1 skips keys that are not bns v1 records" do
    assert Record.parse_key("bns/v1/name/esp32a") == :error
    assert Record.parse_key("bns/v1/name/esp32a/" <> @buid <> "/x") == :error
    assert Record.parse_key("other/v1/name/esp32a/" <> @buid) == :error
    assert Record.parse_key("bns/v1/name/esp32a/NOT-A-BUID") == :error
  end

  test "values round-trip; missing, empty or non-string zid is rejected" do
    value = %{zid: "efcdab8967452301efcdab8967452301"}
    assert value |> Record.encode_value() |> Record.decode_value() == {:ok, value}
    assert Record.decode_value("{}") == :error
    assert Record.decode_value(~s({"zid":""})) == :error
    assert Record.decode_value(~s({"zid":1})) == :error
    assert Record.decode_value("[]") == :error
  end
end
