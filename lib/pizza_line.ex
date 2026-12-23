defmodule PizzaLine do
  @moduledoc """
  Pure state-machine model of a pizza kitchen coordinator.
  """

  alias PizzaLine.Core
  alias PizzaLine.State

  @spec new(keyword()) :: State.t()
  def new(opts \\ []), do: State.new(opts)

  @spec step(State.t(), Core.ask_event()) :: {State.t(), State.reply()}
  def step(%State{} = state, event), do: Core.step(state, event)
end
