defmodule PizzaLine.State do
  @moduledoc """
  Pure state container for the `pizza_line` coordinator.

  Ordering is explicit (`order_order` and `available_dough`) so transitions are
  deterministic and do not depend on map iteration order.
  """

  alias PizzaLine.Order

  @type oven_state :: :idle | {:busy, term()} | :quiet

  @type bake_payload :: %{order_id: term(), dough_id: term()}
  @type reply :: {:bake, bake_payload()} | :wait

  @type t :: %__MODULE__{
          order_order: [term()],
          orders: %{optional(term()) => Order.t()},
          ovens: %{optional(term()) => oven_state()},
          available_dough: [term()],
          replies: %{optional(term()) => reply()}
        }

  defstruct order_order: [], orders: %{}, ovens: %{}, available_dough: [], replies: %{}

  @doc """
  Builds an initial coordinator state.

  Options:
    * `:orders` - ordered list of order IDs (defaults to `"order_1".."order_10"`)
    * `:ovens` - list of oven IDs (defaults to `["oven_1", "oven_2"]`)
    * `:dough_balls` - ordered list of dough IDs (defaults to one per order)
  """
  @spec new(keyword()) :: t()
  def new(opts \\ []) do
    order_ids = Keyword.get(opts, :orders, default_ids("order", 10))
    oven_ids = Keyword.get(opts, :ovens, default_ids("oven", 2))

    dough_ids =
      Keyword.get_lazy(opts, :dough_balls, fn ->
        default_ids("dough", length(order_ids))
      end)

    %__MODULE__{
      order_order: order_ids,
      orders: Map.new(order_ids, &{&1, Order.new(&1)}),
      ovens: Map.new(oven_ids, &{&1, :idle}),
      available_dough: dough_ids,
      replies: %{}
    }
  end

  defp default_ids(_prefix, 0), do: []
  defp default_ids(prefix, count) when count > 0, do: Enum.map(1..count, &"#{prefix}_#{&1}")
end
