defmodule BnsTest do
  use ExUnit.Case, async: true
  doctest Bns, only: [uuid?: 1]
end
