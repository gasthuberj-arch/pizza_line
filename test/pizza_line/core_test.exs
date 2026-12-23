defmodule PizzaLine.CoreTest do
  use ExUnit.Case, async: true

  alias PizzaLine.Core
  alias PizzaLine.Invariants
  alias PizzaLine.State

  describe "deterministic sequential release" do
    test "releases orders and dough balls in explicit order to idle ovens" do
      state = State.new()

      {state, reply1} = Core.step(state, %{type: :ask, request_id: "req_1", oven_id: "oven_1"})
      assert reply1 == {:bake, %{order_id: "order_1", dough_id: "dough_1"}}
      assert state.orders["order_1"].state == :released
      assert state.orders["order_1"].oven_id == "oven_1"
      assert state.orders["order_1"].dough_id == "dough_1"
      assert state.ovens["oven_1"] == {:busy, "order_1"}
      assert state.ovens["oven_2"] == :idle

      {state, reply2} = Core.step(state, %{type: :ask, request_id: "req_2", oven_id: "oven_2"})
      assert reply2 == {:bake, %{order_id: "order_2", dough_id: "dough_2"}}
      assert state.orders["order_2"].state == :released
      assert state.orders["order_2"].oven_id == "oven_2"
      assert state.orders["order_2"].dough_id == "dough_2"
      assert state.ovens["oven_2"] == {:busy, "order_2"}
      assert length(state.available_dough) == 8
      assert :ok == Invariants.check_state(state)
    end
  end

  describe "invariant 3: idempotency" do
    test "repeating a :bake request_id immediately and after intervening events returns the identical reply without mutating state" do
      state0 = State.new()
      req1 = %{type: :ask, request_id: "req_1", oven_id: "oven_1"}

      {state1, reply1} = Core.step(state0, req1)
      assert reply1 == {:bake, %{order_id: "order_1", dough_id: "dough_1"}}

      {state1_retry, reply1_retry} = Core.step(state1, req1)
      assert reply1_retry == reply1
      assert state1_retry == state1

      {state2, reply2} = Core.step(state1, %{type: :ask, request_id: "req_2", oven_id: "oven_2"})
      assert reply2 == {:bake, %{order_id: "order_2", dough_id: "dough_2"}}

      {state2_retry, reply1_late} = Core.step(state2, req1)
      assert reply1_late == reply1
      assert state2_retry == state2
    end

    test "repeating a :wait request_id still returns :wait without mutating state" do
      # Busy oven
      state = State.new(orders: ["o1", "o2"], ovens: ["ov1", "ov2"])
      {state, {:bake, _}} = Core.step(state, %{type: :ask, request_id: "r1", oven_id: "ov1"})
      busy_req = %{type: :ask, request_id: "r_busy", oven_id: "ov1"}
      {state, :wait} = Core.step(state, busy_req)
      {state_after, :wait} = Core.step(state, busy_req)
      assert state_after == state

      # Exhausted orders
      state = State.new(orders: ["o1"], ovens: ["ov1", "ov2"])
      {state, {:bake, _}} = Core.step(state, %{type: :ask, request_id: "r1", oven_id: "ov1"})
      no_order_req = %{type: :ask, request_id: "r_no_order", oven_id: "ov2"}
      {state, :wait} = Core.step(state, no_order_req)
      {state_after, :wait} = Core.step(state, no_order_req)
      assert state_after == state

      # Exhausted dough
      state = State.new(orders: ["o1", "o2"], ovens: ["ov1", "ov2"], dough_balls: ["d1"])
      {state, {:bake, _}} = Core.step(state, %{type: :ask, request_id: "r1", oven_id: "ov1"})
      no_dough_req = %{type: :ask, request_id: "r_no_dough", oven_id: "ov2"}
      {state, :wait} = Core.step(state, no_dough_req)
      {state_after, :wait} = Core.step(state, no_dough_req)
      assert state_after == state

      # Unknown oven
      state = State.new()
      unknown_req = %{type: :ask, request_id: "r_unknown", oven_id: "ghost_oven"}
      {state, :wait} = Core.step(state, unknown_req)
      {state_after, :wait} = Core.step(state, unknown_req)
      assert state_after == state
    end
  end

  describe "invariant 1: single-release" do
    test "releases each order at most once across 5 ovens, 3 orders, and duplicate request_ids" do
      state =
        State.new(
          orders: ["order_1", "order_2", "order_3"],
          ovens: ["oven_1", "oven_2", "oven_3", "oven_4", "oven_5"]
        )

      events = [
        %{type: :ask, request_id: "r1", oven_id: "oven_1"},
        %{type: :ask, request_id: "r1", oven_id: "oven_1"},
        %{type: :ask, request_id: "r2", oven_id: "oven_2"},
        %{type: :ask, request_id: "r3", oven_id: "oven_3"},
        %{type: :ask, request_id: "r2", oven_id: "oven_2"},
        %{type: :ask, request_id: "r4", oven_id: "oven_4"},
        %{type: :ask, request_id: "r5", oven_id: "oven_5"}
      ]

      assert {:ok, final_state, replies} = Invariants.verify_trace(state, events)

      assert replies == [
               {:bake, %{order_id: "order_1", dough_id: "dough_1"}},
               {:bake, %{order_id: "order_1", dough_id: "dough_1"}},
               {:bake, %{order_id: "order_2", dough_id: "dough_2"}},
               {:bake, %{order_id: "order_3", dough_id: "dough_3"}},
               {:bake, %{order_id: "order_2", dough_id: "dough_2"}},
               :wait,
               :wait
             ]

      assert final_state.ovens["oven_4"] == :idle
      assert final_state.ovens["oven_5"] == :idle
      assert final_state.available_dough == []
    end
  end

  describe "guards and edge cases" do
    test "busy oven sending a new request_id receives :wait" do
      state = State.new()
      {state, {:bake, _}} = Core.step(state, %{type: :ask, request_id: "r1", oven_id: "oven_1"})
      {state, reply} = Core.step(state, %{type: :ask, request_id: "r2", oven_id: "oven_1"})

      assert reply == :wait
      assert state.orders["order_2"].state == :queued
      assert length(state.available_dough) == 9
    end

    test "unknown oven receives :wait" do
      state = State.new()
      {state, reply} = Core.step(state, %{type: :ask, request_id: "r1", oven_id: "oven_99"})

      assert reply == :wait
      assert state.orders["order_1"].state == :queued
      assert length(state.available_dough) == 10
    end

    test "empty order list creates zero dough balls and returns :wait" do
      state = State.new(orders: [], ovens: ["oven_1"])
      assert state.order_order == []
      assert state.orders == %{}
      assert state.available_dough == []

      {next_state, reply} = Core.step(state, %{type: :ask, request_id: "r1", oven_id: "oven_1"})
      assert reply == :wait
      assert next_state.ovens["oven_1"] == :idle
      assert :ok == Invariants.check_state(next_state)
    end

    test "dough exhaustion stops further releases even when orders and ovens are available" do
      state =
        State.new(
          orders: ["o1", "o2", "o3"],
          ovens: ["ov1", "ov2", "ov3"],
          dough_balls: ["d1"]
        )

      events = [
        %{type: :ask, request_id: "r1", oven_id: "ov1"},
        %{type: :ask, request_id: "r2", oven_id: "ov2"},
        %{type: :ask, request_id: "r3", oven_id: "ov3"}
      ]

      assert {:ok, final_state, replies} = Invariants.verify_trace(state, events)

      assert replies == [
               {:bake, %{order_id: "o1", dough_id: "d1"}},
               :wait,
               :wait
             ]

      assert final_state.orders["o1"].state == :released
      assert final_state.orders["o2"].state == :queued
      assert final_state.orders["o3"].state == :queued
      assert final_state.available_dough == []
    end
  end

  describe "randomized trace verification" do
    test "200 seeded random sequences of 50 ask events satisfy invariants 1, 2, and 3" do
      rng = :rand.seed_s(:exsss, {101, 202, 303})

      Enum.reduce(1..200, rng, fn run_id, acc_rng ->
        {n_orders, acc_rng} = :rand.uniform_s(12, acc_rng)
        {n_ovens, acc_rng} = :rand.uniform_s(6, acc_rng)
        {n_dough, acc_rng} = :rand.uniform_s(14, acc_rng)

        orders = Enum.map(1..n_orders, &"order_#{&1}")
        ovens = Enum.map(1..n_ovens, &"oven_#{&1}")

        dough_balls =
          if rem(run_id, 10) == 0 do
            []
          else
            Enum.map(1..n_dough, &"dough_#{&1}")
          end

        # Mix valid and invalid ovens, and draw request_ids from a small pool to force retries.
        oven_pool = ovens ++ ["unknown_oven"]
        req_pool_size = n_orders + n_ovens + 5

        {events, acc_rng} =
          Enum.map_reduce(1..50, acc_rng, fn _step, r ->
            {req_idx, r} = :rand.uniform_s(req_pool_size, r)
            {oven_idx, r} = :rand.uniform_s(length(oven_pool), r)

            event = %{
              type: :ask,
              request_id: "req_#{req_idx}",
              oven_id: Enum.at(oven_pool, oven_idx - 1)
            }

            {event, r}
          end)

        state = State.new(orders: orders, ovens: ovens, dough_balls: dough_balls)

        assert {:ok, _final_state, _replies} = Invariants.verify_trace(state, events),
               "trace failed on run #{run_id}"

        acc_rng
      end)
    end
  end
end
