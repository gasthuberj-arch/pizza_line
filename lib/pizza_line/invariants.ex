defmodule PizzaLine.Invariants do
  @moduledoc """
  Invariant checkers for `pizza_line` state and event traces.

  Milestone 0 checks:
    * Invariant 1: An order is released at most once (across distinct request IDs).
    * Invariant 2: A dough ball is assigned to at most one order.
    * Invariant 3: The same request ID produces the same reply and does not mutate state.
  """

  alias PizzaLine.Core
  alias PizzaLine.State

  @spec check_state(State.t()) :: :ok | {:error, term()}
  def check_state(%State{} = state) do
    with :ok <- check_single_release(state) do
      check_unique_dough(state)
    end
  end

  @spec verify_trace(State.t(), [Core.ask_event()]) ::
          {:ok, State.t(), [State.reply()]} | {:error, term()}
  def verify_trace(%State{} = initial_state, events) do
    with :ok <- check_state(initial_state) do
      do_verify_trace(initial_state, events, %{}, [])
    end
  end

  defp do_verify_trace(state, [], _seen_replies, acc_replies) do
    {:ok, state, Enum.reverse(acc_replies)}
  end

  defp do_verify_trace(state, [event | rest], seen_replies, acc_replies) do
    {next_state, reply} = Core.step(state, event)

    with :ok <- check_idempotency(event, state, next_state, reply, seen_replies),
         :ok <- check_state(next_state) do
      updated_seen = Map.put_new(seen_replies, event.request_id, reply)
      do_verify_trace(next_state, rest, updated_seen, [reply | acc_replies])
    end
  end

  defp check_idempotency(%{request_id: req_id}, state, next_state, reply, seen_replies) do
    case Map.fetch(seen_replies, req_id) do
      :error ->
        :ok

      {:ok, prev_reply} when reply != prev_reply ->
        {:error, {:invariant_3_reply_mismatch, req_id, prev_reply, reply}}

      {:ok, _prev_reply} when next_state != state ->
        {:error, {:invariant_3_state_mutated, req_id}}

      {:ok, _prev_reply} ->
        :ok
    end
  end

  defp check_single_release(%State{} = state) do
    released_order_ids =
      for {_req_id, {:bake, %{order_id: oid}}} <- state.replies, do: oid

    busy_order_ids =
      for {_oven_id, {:busy, oid}} <- state.ovens, do: oid

    cond do
      not all_unique?(released_order_ids) ->
        {:error, {:invariant_1_duplicate_order_release, released_order_ids}}

      not Enum.all?(released_order_ids, &order_released?(state, &1)) ->
        {:error, {:invariant_1_released_order_still_queued_or_missing, released_order_ids}}

      not all_unique?(busy_order_ids) ->
        {:error, {:invariant_1_order_on_multiple_ovens, busy_order_ids}}

      true ->
        :ok
    end
  end

  defp order_released?(%State{orders: orders}, order_id) do
    case Map.fetch(orders, order_id) do
      {:ok, order} -> order.state != :queued
      :error -> false
    end
  end

  defp check_unique_dough(%State{} = state) do
    assigned_dough_ids =
      state.orders
      |> Map.values()
      |> Enum.map(& &1.dough_id)
      |> Enum.reject(&is_nil/1)

    replied_dough_ids =
      for {_req_id, {:bake, %{dough_id: did}}} <- state.replies, do: did

    available_set = MapSet.new(state.available_dough)

    cond do
      not all_unique?(assigned_dough_ids) ->
        {:error, {:invariant_2_duplicate_assigned_dough, assigned_dough_ids}}

      Enum.any?(assigned_dough_ids, &MapSet.member?(available_set, &1)) ->
        {:error, {:invariant_2_assigned_dough_still_available, assigned_dough_ids}}

      not all_unique?(replied_dough_ids) ->
        {:error, {:invariant_2_duplicate_replied_dough, replied_dough_ids}}

      true ->
        :ok
    end
  end

  defp all_unique?(list), do: length(list) == length(Enum.uniq(list))
end
