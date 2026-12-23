defmodule PizzaLine.Order do
  @moduledoc """
  Represents a single pizza order tracked by the coordinator.

  `last_state` is `nil` in all normal states and populated only when the order
  transitions into `:unknown` (`:released` or `:baking`).
  """

  @type state ::
          :queued
          | :held
          | :released
          | :baking
          | :done
          | :cancelled
          | :unknown

  @type last_state :: nil | :released | :baking

  @type t :: %__MODULE__{
          id: term(),
          state: state(),
          last_state: last_state(),
          oven_id: term() | nil,
          dough_id: term() | nil
        }

  @enforce_keys [:id]
  defstruct [:id, state: :queued, last_state: nil, oven_id: nil, dough_id: nil]

  @spec new(term()) :: t()
  def new(id), do: %__MODULE__{id: id}
end
