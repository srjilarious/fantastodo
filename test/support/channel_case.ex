defmodule FantastodoWeb.ChannelCase do
  @moduledoc "Test case for channel tests."
  use ExUnit.CaseTemplate

  using do
    quote do
      import Phoenix.ChannelTest
      import FantastodoWeb.ChannelCase

      @endpoint FantastodoWeb.Endpoint
    end
  end

  setup tags do
    Fantastodo.DataCase.setup_sandbox(tags)
    :ok
  end
end
