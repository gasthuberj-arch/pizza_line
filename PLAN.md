# `pizza_line` Project Plan

## Scope

A pure state-machine model of a pizza kitchen coordinator. Default configuration: two ovens, ten orders, finite dough balls. No processes, clock, or I/O in the core logic.

Core entry point:

```elixir
step(state, event) :: {state, reply}
```

## Data Model

### Parameterized Initial State (`PizzaLine.State.new/1`)

`State.new/1` accepts `:orders`, `:ovens`, and `:dough_balls` so Phase 1 (2 ovens, 10 orders), Phase 3 (10,000 requests), and Phase 4 / Lynx (2 ovens, 2 orders) all run the exact same core module without bounding hacks.

### Order

| Field | Type | Notes |
| --- | --- | --- |
| `id` | `term()` (default `"order_1".."order_10"`) | Deterministic identifier. |
| `state` | `:queued \| :held \| :released \| :baking \| :done \| :cancelled \| :unknown` | Current coordinator-known state. |
| `last_state` | `nil \| :released \| :baking` | `nil` in all normal states. Populated **only** when transitioning into `:unknown` (keeps normal state canonical for model checking; full history lives in the append-only event log). |
| `oven_id` | `term() \| nil` | Assigned oven while in flight / completed. |
| `dough_id` | `term() \| nil` | Assigned dough ball ID once released; never reclaimed on `:unknown`. |

### Oven

Each oven in `state.ovens` maps `oven_id => oven_state`:

* `:idle` — ready to receive an order via `ask`.
* `{:busy, order_id}` — currently owns a `:released` or `:baking` order.
* `:quiet` — lost contact during an in-flight order; blocked and returns `:wait` to future `ask` requests until externally reset (a pizza may still be physically inside).

### Dough Balls

* Explicit IDs (`"dough_1".."dough_k"`) stored in an ordered list `state.available_dough`.
* Assigned deterministically from the head of `available_dough` when an order transitions `:queued -> :released`.
* Never reclaimed on `:unknown` (the oven may already have consumed the dough).

### Deterministic Ordering

* Queue ordering is defined by `state.order_order` (an explicit list of order IDs), never by Elixir `Map` iteration order.
* The next order to release is the first ID in `state.order_order` whose `state == :queued`.
* `resume` (`:held -> :queued`) therefore returns an order to its original queue position automatically.
* All data shapes are chosen to serialize cleanly to JSON for the Rust port.

### Idempotency Cache

* `state.replies` maps `request_id => reply`.
* When a `request_id` is seen again, `step/2` immediately returns `{state, cached_reply}` with zero state mutation.
* Clients must not reuse a `request_id` for a different payload. Polling again after `:wait` requires a new `request_id`.
* `state.replies` is an unbounded map in the Elixir reference model. For bounded-memory / hard-WCET targets (such as the Rust port), replace it with a fixed-capacity ring buffer (last `K` requests) or a per-oven last-`request_id` slot (`O(1)` time, `O(ovens)` memory).

## Event & Reply Contract

Every event is a plain JSON-friendly map carrying a `request_id`:

| Event | Shape | Reply |
| --- | --- | --- |
| `ask` | `%{type: :ask, request_id: req_id, oven_id: oven_id}` | `{:bake, %{order_id: order_id, dough_id: dough_id}} \| :wait` |
| `started` | `%{type: :started, request_id: req_id, oven_id: oven_id, order_id: order_id}` | `:ok \| {:error, reason}` |
| `finished` | `%{type: :finished, request_id: req_id, oven_id: oven_id, order_id: order_id}` | `:ok \| {:error, reason}` |
| `hold` | `%{type: :hold, request_id: req_id, order_id: order_id}` | `:ok \| {:error, reason}` |
| `resume` | `%{type: :resume, request_id: req_id, order_id: order_id}` | `:ok \| {:error, reason}` |
| `cancel` | `%{type: :cancel, request_id: req_id, order_id: order_id}` | `:ok \| {:error, reason}` |
| `oven_quiet` | `%{type: :oven_quiet, request_id: req_id, oven_id: oven_id}` | `:ok \| {:error, reason}` |

*(Milestone 0 implements only `ask`; the remaining 6 events are implemented in Phase 1.)*

## State Transitions & Edge Cases

| Event | Valid From State(s) | New State | Side Effects / Guards |
| --- | --- | --- | --- |
| `ask` | `:queued` (first in `order_order`) | `:released` | Only if `oven_id` is `:idle`, a `:queued` order exists, and `available_dough` is non-empty. Sets oven to `{:busy, order_id}`, consumes head dough ball. Otherwise replies `:wait`. |
| `started` | `:released` | `:baking` | Only if `order_id` is currently assigned to `oven_id`. |
| `finished` | `:baking` | `:done` | Only if `order_id` is currently assigned to `oven_id`; frees oven to `:idle`. Requires `:baking` (skipped `started` is rejected). |
| `hold` | `:queued` | `:held` | Only from `:queued`. |
| `resume` | `:held` | `:queued` | Returns to original position in `order_order`. |
| `cancel` | `:queued`, `:held` | `:cancelled` | Rejected from `:released`, `:baking`, `:done`, `:unknown` (enforces Invariant 4). |
| `oven_quiet` | `:released`, `:baking` (oven's assigned order) | `:unknown` | Sets `last_state` to the prior state (`:released \| :baking`), keeps dough consumed, marks oven `:quiet` (blocked; returns `:wait` on future `ask`). |

Key edge cases:

* **Why `:unknown` exists:** It models coordinator *knowledge*, not omniscient physical truth. Only in-flight orders (`:released`, `:baking`) on the quiet oven move to `:unknown`; `:queued`, `:held`, `:cancelled`, and `:done` orders are unaffected.
* **`:unknown` is terminal:** Late `started`/`finished` messages for an `:unknown` order are rejected rather than overwriting uncertainty.
* **Busy / quiet / unknown ovens:** Sending a new `ask` (fresh `request_id`) from a `{:busy, _}`, `:quiet`, or unknown oven returns `:wait`.

## Invariants

1. **An order is released at most once.**
   *(Checked across distinct `request_id`s in `state.replies` so Invariant 3 retries returning the same cached `{:bake, ...}` reply are not conflated with double-release.)*
2. **A dough ball is assigned to at most one order.**
   *(No duplicate `dough_id` across orders, no overlap with `available_dough`, and no duplicate `dough_id` across distinct `{:bake, ...}` entries in `state.replies`.)*
3. **The same request ID produces the same reply** (and leaves state unchanged on replay).
4. **An order cannot be both `cancelled` and `released`.**
5. **A `held` order remains `held` until `resume` or `cancel`.**
6. **When `oven_quiet` fires, the assigned order moves to `unknown` (with `last_state` recorded) and does not return to `queued` automatically.**

## Weekend Execution (8–9 hours total)

| Phase | Time | Deliverable | Exit Criteria |
| --- | --- | --- | --- |
| **1. Pure Logic** | 2 hrs | `step(state, event) :: {state, reply}` | StreamData passes random event sequences without violating invariants 1–6. |
| **2. GenServer + Disk Log** | 2 hrs | Persistence wrapper that writes before replying and replays on startup. | Kill process between write and reply; retry returns the identical reply. |
| **3. Fault Injection** | 1–2 hrs | Harness simulating duplicate requests, late replies, and quiet ovens. Track p50, p99, max latency. | 10,000-request run violates 0 invariants; count of replies > 50 ms is recorded. |
| **4. Model Checking (Lynx)** | 3 hrs | In-memory variant (no disk log), 2 ovens, 2 orders. Requires Elixir 1.18+, Elan, Lynx 0.4+. | Passes on valid code; fails when `oven_quiet` is mutated to re-queue the order. |

*Cut line:* Stop after Phase 3 if time runs out.

### Phase 2–4 Architectural Notes

* **Phase 2 (`:disk_log`):** Append-only event replay (`Enum.reduce(events, init_state, ...)`) reconstructs the exact state and `replies` map on restart and verifies determinism. Call `:disk_log.sync/1` before replying; skip logging duplicate `request_id` cache hits so retry storms do not bloat the log. Provide an injectable `after_write` hook to deterministically test killing the GenServer between `:disk_log.sync/1` and `GenServer.reply/2`.
* **Phase 3 (10,000-request harness):** Account for `:disk_log.sync/1` fsync latency when recording `> 50 ms` replies; run either larger order/dough counts, multiple episodes, or intentional retry/late-message storms on 10 orders.
* **Phase 4 (Lynx):** Draw `request_id` from a small finite set in the model-checking harness to avoid state-space explosion while keeping `step/2` agnostic to ID type. Keeping `last_state == nil` outside `:unknown` collapses `queued -> held -> queued` back to the same state.

## Milestone 0 (Done)

Completed: `ask` event with Invariants 1–3, unit and randomized trace tests, Elixir 1.20.4 / OTP 29 Nix flake, and GitHub Actions CI.

Scope delivered:

* State tracks `order_order`, `orders`, `ovens`, `available_dough`, and `replies` (`request_id => reply`).
* Verify idempotency (repeated `request_id` for both `{:bake, ...}` and `:wait`), single-release, and dough uniqueness before adding the remaining 6 events.

## Follow-on Work

* **Rust Port & Static WCET / Real-Time Bounds:** Export Elixir test runs as JSON; implement `step` in Rust and assert identical outputs. Target `no_std` / zero heap allocation (fixed-size arrays for orders, ovens, and a bounded reply cache) with statically bounded loops so `step` is amenable to hard WCET analysis (e.g., AbsInt aiT, OTAWA, Platin, or cycle-accurate MCU profiling), keeping I/O (OPC UA sockets, persistence/NVRAM vs. POSIX `fsync`) outside the pure `step` budget. Split responsibility explicitly: Elixir/BEAM + Linux proves functional correctness and measures soft real-time tail latency (p50/p99/max); the bounded Rust port targets hard WCET.
* **Reusable Verification Kernel (Rule of Two/Three):** Do not extract after `pizza_line` alone. After building a second distinct domain, extract only the shared runtime and verification harness (not a generic config DSL) behind a small Elixir Behaviour (`init`, `step`, `check_invariants`, `event_generator`) covering idempotency, crash-safe WAL replay, StreamData + fault injection, and JSON conformance trace export. Longer-term productization path: wrap around a concrete protocol vertical (e.g., black-box OPC UA / PLC verifier + operator UI for `:unknown` quarantine and replay), paired with AI-assisted spec drafting anchored by deterministic verification.
* **OPC UA:** Wire the Rust binary to the `async-opcua` sample server.
* **Quint Spec:** Model two kitchens sharing one order queue to expose race conditions causing double-release.

## Legal / Hygiene Constraints

* Zero work documents, names, or data on personal hardware.
* Verify employment contract IP clauses before reusing any code at work.
