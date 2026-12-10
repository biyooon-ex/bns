defmodule Bns.Buid do
  @moduledoc """
  BEAM UUIDs (buids).

  A buid identifies a BEAM machine-wise: it is unique and stays the same
  across restarts. It is a name-based UUID (version 5, SHA-1) made from a
  value fixed to the device (decision 28):

      buid = uuid_v5(namespace(), device_seed <> "/" <> instance)

  | Environment | device_seed |
  | --- | --- |
  | AtomVM (ESP32) | `:esp.get_default_mac/0`, in lowercase hex |
  | Nerves | `Nerves.Runtime.serial_number/0` |
  | macOS | `IOPlatformUUID` from `ioreg` |
  | Linux | `/etc/machine-id` |

  `instance` tells apart several BEAMs on one device; it is empty by default.
  The device seed goes through SHA-1, so it cannot be read back from the
  buid.

  The namespace is `uuid_v5(NAMESPACE_URL, "https://github.com/biyooon-ex/bns")`.
  """

  import Bitwise

  # :esp exists only on AtomVM for ESP32, Nerves.Runtime only on Nerves.
  @compile {:no_warn_undefined, [:esp, Nerves.Runtime]}

  # RFC 9562 NAMESPACE_URL, 6ba7b811-9dad-11d1-80b4-00c04fd430c8.
  @namespace_url <<0x6B, 0xA7, 0xB8, 0x11, 0x9D, 0xAD, 0x11, 0xD1, 0x80, 0xB4, 0x00, 0xC0, 0x4F,
                   0xD4, 0x30, 0xC8>>
  @namespace_name "https://github.com/biyooon-ex/bns"

  @doc """
  The namespace UUID of bns, as 16 bytes.
  """
  @spec namespace() :: <<_::128>>
  def namespace, do: uuid_v5_bytes(@namespace_url, @namespace_name)

  @doc """
  Returns the buid of this BEAM.

  Options:

  - `:buid` — use this buid as is (it must be a lowercase UUID with hyphens).
  - `:device_seed` — use this instead of reading the device.
  - `:instance` — tells apart several BEAMs on one device. Default `""`.
  """
  @spec generate(keyword()) :: {:ok, binary()} | {:error, term()}
  def generate(opts \\ []) do
    case Keyword.fetch(opts, :buid) do
      {:ok, buid} ->
        if Bns.Record.valid_buid?(buid), do: {:ok, buid}, else: {:error, :invalid_buid}

      :error ->
        instance = Keyword.get(opts, :instance, "")

        seed =
          case Keyword.fetch(opts, :device_seed) do
            {:ok, seed} -> {:ok, seed}
            :error -> device_seed()
          end

        with {:ok, seed} <- seed do
          {:ok, from_seed(seed, instance)}
        end
    end
  end

  @doc """
  Makes a buid from a device seed and an instance.

      iex> Bns.Buid.from_seed("dev", "") == Bns.Buid.from_seed("dev", "")
      true
      iex> Bns.Buid.from_seed("dev", "") == Bns.Buid.from_seed("dev", "2")
      false
  """
  @spec from_seed(binary(), binary()) :: binary()
  def from_seed(seed, instance) when is_binary(seed) and is_binary(instance) do
    namespace()
    |> uuid_v5_bytes(seed <> "/" <> instance)
    |> Bns.Zid.uuid_from_bytes()
  end

  @doc """
  Makes a version 5 UUID string.

      iex> dns = <<0x6B, 0xA7, 0xB8, 0x10, 0x9D, 0xAD, 0x11, 0xD1, 0x80, 0xB4, 0x00, 0xC0, 0x4F, 0xD4, 0x30, 0xC8>>
      iex> Bns.Buid.uuid_v5(dns, "python.org")
      "886313e1-3b8a-5372-9b90-0c9aee199e5d"
  """
  @spec uuid_v5(<<_::128>>, binary()) :: binary()
  def uuid_v5(namespace, name), do: namespace |> uuid_v5_bytes(name) |> Bns.Zid.uuid_from_bytes()

  defp uuid_v5_bytes(<<_::128>> = namespace, name) when is_binary(name) do
    <<a::binary-size(6), b6, b7, b8, rest::binary-size(7), _::binary>> =
      :crypto.hash(:sha, namespace <> name)

    <<a::binary, 0x50 ||| (b6 &&& 0x0F), b7, 0x80 ||| (b8 &&& 0x3F), rest::binary>>
  end

  @doc """
  Reads the device seed of this machine (see the table above).
  """
  @spec device_seed() :: {:ok, binary()} | {:error, term()}
  def device_seed do
    cond do
      Bns.Platform.atomvm?() -> esp32_seed()
      Code.ensure_loaded?(Nerves.Runtime) -> nerves_seed()
      true -> os_seed(:os.type())
    end
  end

  defp esp32_seed do
    case :esp.get_default_mac() do
      {:ok, mac} -> {:ok, Base.encode16(mac, case: :lower)}
      error -> {:error, {:esp_get_default_mac, error}}
    end
  rescue
    e -> {:error, {:esp_get_default_mac, e}}
  end

  defp nerves_seed do
    # bns does not depend on nerves_runtime; this runs only when it is loaded.
    case Nerves.Runtime.serial_number() do
      seed when is_binary(seed) and seed != "" -> {:ok, seed}
      other -> {:error, {:nerves_serial_number, other}}
    end
  end

  defp os_seed({:unix, :darwin}) do
    {out, 0} = System.cmd("ioreg", ["-rd1", "-c", "IOPlatformExpertDevice"])

    case :binary.split(out, "\"IOPlatformUUID\" = \"") do
      [_, rest] -> {:ok, rest |> :binary.split("\"") |> hd()}
      _ -> {:error, :no_platform_uuid}
    end
  rescue
    e -> {:error, {:ioreg, e}}
  end

  defp os_seed({:unix, :linux}) do
    case File.read("/etc/machine-id") do
      {:ok, id} ->
        case String.trim(id) do
          "" -> {:error, :empty_machine_id}
          id -> {:ok, id}
        end

      {:error, reason} ->
        {:error, {:machine_id, reason}}
    end
  end

  defp os_seed(os), do: {:error, {:unsupported_os, os}}
end
