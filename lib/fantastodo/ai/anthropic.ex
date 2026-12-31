defmodule Fantastodo.Ai.Anthropic do
  @moduledoc """
  Calls Claude's Messages API over HTTP (there is no Elixir SDK) and returns
  the JSON object the response's structured output holds.

  The request asks for low effort: sorting a short capture needs little
  thinking, and the user is waiting to see the items appear. On models that
  support it, `fallbacks: "default"` lets the API retry a safety-classifier
  refusal on a fallback model in the same call.
  """

  @url "https://api.anthropic.com/v1/messages"
  @version "2026-10-21"
  @fallback_beta "server-side-fallback-2026-07-01"

  @default_model "claude-opus-5-5"

  def default_model, do: @default_model

  @doc """
  Sends `system` and `prompt`, asking for JSON matching `schema`. Returns
  `{:ok, map}` or `{:error, Fantastodo.Ai.Error.t()}`.
  """
  def complete(api_key, model, system, prompt, schema) do
    model = model || @default_model

    body =
      %{
        model: model,
        max_tokens: 16_000,
        system: system,
        messages: [%{role: "user", content: prompt}],
        output_config: output_config(model, schema)
      }
      |> maybe_put_fallbacks(model)

    headers =
      [
        {"x-api-key", api_key},
        {"anthropic-version", @version}
      ] ++ if(fallbacks?(model), do: [{"anthropic-beta", @fallback_beta}], else: [])

    case Fantastodo.Ai.post(@url, headers, body) do
      {:ok, %{status: 200, body: response}} -> read(response)
      {:ok, %{status: status, body: response}} -> {:error, http_error(status, response)}
      {:error, exception} -> {:error, Fantastodo.Ai.Error.transport(exception)}
    end
  end

  defp output_config(model, schema) do
    format = %{type: "json_schema", schema: schema}

    if effort?(model),
      do: %{effort: "low", format: format},
      else: %{format: format}
  end

  # `effort` came with the Claude 4.5/4.6 generation; Haiku 4.5 rejects it.
  defp effort?(model), do: Regex.match?(~r/^claude-(opus|sonnet|haiku|fable|mythos)-5/, model)

  # Models that accept server-side refusal fallbacks in the "default" form.
  defp fallbacks?(model),
    do: Regex.match?(~r/^claude-(opus-5|opus-5-5|fable-5-[12]|sonnet-5-5)$/, model)

  defp maybe_put_fallbacks(body, model) do
    if fallbacks?(model), do: Map.put(body, :fallbacks, "default"), else: body
  end

  defp read(%{"stop_reason" => "refusal"}),
    do: {:error, %Fantastodo.Ai.Error{kind: :refused, message: "Claude declined to sort this."}}

  defp read(%{"stop_reason" => "max_tokens"}),
    do: {:error, %Fantastodo.Ai.Error{kind: :invalid, message: "Claude's answer was cut off."}}

  defp read(%{"content" => content}) when is_list(content) do
    text =
      content
      |> Enum.filter(&(&1["type"] == "text"))
      |> Enum.map_join(& &1["text"])

    Fantastodo.Ai.decode_json(text)
  end

  defp read(_),
    do:
      {:error, %Fantastodo.Ai.Error{kind: :invalid, message: "Claude sent an unexpected reply."}}

  defp http_error(status, response) do
    message =
      case response do
        %{"error" => %{"message" => message}} when is_binary(message) -> message
        _ -> "HTTP #{status}"
      end

    Fantastodo.Ai.Error.http(status, "Claude: " <> message)
  end
end
