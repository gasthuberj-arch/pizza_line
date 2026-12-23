# pizza_line

A pure Elixir state-machine model of a pizza kitchen coordinator — two ovens, ten orders, finite dough balls, with no processes, clock, or I/O in the core logic.

See [PLAN.md](PLAN.md) for the full specification, invariants, state transitions, and execution phases.

## Development

```bash
mix format --check-formatted
mix compile --warnings-as-errors
mix test
```
