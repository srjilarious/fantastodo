defmodule FantastodoWeb.ErrorJSON do
  @moduledoc """
  This module is invoked by your endpoint in case of errors on JSON requests.

  See config/config.exs.
  """

  # If you want to customize a particular status code,
  # you may add your own clauses, such as:
  #
  # def render("500.json", _assigns) do
  #   %{errors: %{detail: "Internal Server Error"}}
  # end

  # By default, Phoenix returns the status message from
  # the template name. For example, "404.json" becomes
  # "Not Found".
  def render(template, _assigns) do
    # Same shape as the API's own errors: %{error: %{code, message}}.
    message = Phoenix.Controller.status_message_from_template(template)
    code = message |> String.downcase() |> String.replace(" ", "_")
    %{error: %{code: code, message: message}}
  end
end
