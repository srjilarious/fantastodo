defmodule Fantastodo.Ai.Error do
  @moduledoc """
  Why an AI sort failed. `kind` decides whether the job tries again:

    * `:retry` - rate limits, server errors and network trouble
    * `:auth` - the key was refused
    * `:refused` - the model declined
    * `:invalid` - the answer couldn't be used
    * `:not_configured` - no provider or key saved
  """
  defexception [:kind, :message]

  @type t :: %__MODULE__{kind: atom(), message: String.t()}

  @doc "Whether another attempt might succeed."
  def retryable?(%__MODULE__{kind: kind}), do: kind == :retry

  def http(status, message) when status in [401, 403],
    do: %__MODULE__{kind: :auth, message: message}

  def http(status, message) when status in [408, 409, 429] or status >= 500,
    do: %__MODULE__{kind: :retry, message: message}

  def http(_status, message), do: %__MODULE__{kind: :invalid, message: message}

  def transport(exception),
    do: %__MODULE__{
      kind: :retry,
      message: "Couldn't reach the AI service: " <> Exception.message(exception)
    }
end
