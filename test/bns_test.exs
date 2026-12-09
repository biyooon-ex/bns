defmodule BnsTest do
  use ExUnit.Case
  doctest Bns

  test "greets the world" do
    assert Bns.hello() == :world
  end
end
