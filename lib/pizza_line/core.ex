defmodule PizzaLine.Core do
  @moduledoc """
  Pure state-transition function for the `pizza_line` coordinator.

  Milestone 0 implements only the `:ask` event.
  """

  alias PizzaLine.State

  @type ask_event :: %{
          type: :ask,
          request_id: term(),
          oven_id: term()
        }

  @spec step(State.t(), ask_event()) :: {State.t(), State.reply()}
  def step(%State{} = state, %{type: :ask, request_id: req_id, oven_id: oven_id}) do
    case Map.fetch(state.replies, req_id) do
      {:ok, cached_reply} ->
        {state, cached_reply}

      :error ->
        handle_ask(state, req_id, oven_id)
    end
  end

  defp handle_ask(%State{} = state, req_id, oven_id) do
    with :idle <- Map.get(state.ovens, oven_id),
         next_order_id when not is_nil(next_order_id) <- find_next_queued(state),
         [dough_id | rest_dough] <- state.available_dough do
      order = %{
        state.orders[next_order_id]
        | state: :released,
          oven_id: oven_id,
          dough_id: dough_id
      }

      reply = {:bake, %{order_id: next_order_id, dough_id: dough_id}}

      new_state = %{
        state
        | orders: Map.put(state.orders, next_order_id, order),
          ovens: Map.put(state.ovens, oven_id, {:busy, next_order_id}),
          available_dough: rest_dough,
          replies: Map.put(state.replies, req_id, reply)
      }

      {new_state, reply}
    else
      _ ->
        new_state = %{state | replies: Map.put(state.replies, req_id, :wait)}
        {new_state, :wait}
    end
  end

  defp find_next_queued(%State{order_order: order_order, orders: orders}) do
    Enum.find(order_order, fn order_id ->
      orders[order_id].state == :queued
    end)
  end
end
