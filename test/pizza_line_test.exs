defmodule PizzaLineTest do
  use ExUnit.Case, async: true

  test "delegates new/0, new/1, and step/2 to State and Core" do
    state = PizzaLine.new()
    assert length(state.order_order) == 10
    assert Map.keys(state.ovens) |> Enum.sort() == ["oven_1", "oven_2"]
    assert length(state.available_dough) == 10

    {next_state, reply} =
      PizzaLine.step(state, %{type: :ask, request_id: "r1", oven_id: "oven_1"})

    assert reply == {:bake, %{order_id: "order_1", dough_id: "dough_1"}}
    assert next_state.orders["order_1"].state == :released

    custom = PizzaLine.new(orders: ["a"], ovens: ["o1"], dough_balls: ["d1"])
    assert custom.order_order == ["a"]
    assert custom.available_dough == ["d1"]
  end
end
