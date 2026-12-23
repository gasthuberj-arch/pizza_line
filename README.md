# pizza_line

A pure Elixir state-machine model of a pizza kitchen coordinator — two ovens, ten orders, finite dough balls, with no processes, clock, or I/O in the core logic.

See [PLAN.md](PLAN.md) for the full specification, invariants, state transitions, and execution phases.

## Development

Requires Elixir 1.20+ and Erlang/OTP 29. With Nix (or `direnv`):

```bash
nix develop   # or: direnv allow
```

```bash
mix format --check-formatted
mix compile --warnings-as-errors
mix test
```
