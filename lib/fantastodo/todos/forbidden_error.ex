defmodule Fantastodo.Todos.ForbiddenError do
  @moduledoc "Raised when a scope tries to change a list it may only view."
  defexception message: "Forbidden", plug_status: 403
end
