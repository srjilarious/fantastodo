defmodule Fantastodo.Ai.OpenAI do
  @moduledoc """
  Calls OpenAI's Chat Completions API with a strict JSON schema response
  format and returns the decoded object. There is no default model: the
  user names one in Settings.
  """

  @url "https://api.openai.com/v1/chat/completions"

  @doc """
  Sends `system` and `prompt`, asking for JSON matching `schema`. Returns
  `{:ok, map}` or `{:error, Fantastodo.Ai.Error.t()}`.
  """
  def complete(api_key, model, system, prompt, schema) do
    body = %{
      model: model,
      messages: [
        %{role: "system", content: system},
        %{role: "user", content: prompt}
      ],
      response_format: %{
        type: "json_schema",
        json_schema: %{name: "sorted_capture", strict: true, schema: schema}
      }
    }

    headers = [{"authorization", "Bearer " <> api_key}]

    case Fantastodo.Ai.post(@url, headers, body) do
      {:ok, %{status: 200, body: response}} -> read(response)
      {:ok, %{status: status, body: response}} -> {:error, http_error(status, response)}
      {:error, exception} -> {:error, Fantastodo.Ai.Error.transport(exception)}
    end
  end

  defp read(%{"choices" => [%{"message" => message} | _]}) do
    case message do
      %{"refusal" => refusal} when is_binary(refusal) ->
        {:error, %Fantastodo.Ai.Error{kind: :refused, message: "OpenAI declined: " <> refusal}}

      %{"content" => content} when is_binary(content) ->
        Fantastodo.Ai.decode_json(content)

      _ ->
        {:error, %Fantastodo.Ai.Error{kind: :invalid, message: "OpenAI sent no answer."}}
    end
  end

  defp read(_),
    do:
      {:error, %Fantastodo.Ai.Error{kind: :invalid, message: "OpenAI sent an unexpected reply."}}

  defp http_error(status, response) do
    message =
      case response do
        %{"error" => %{"message" => message}} when is_binary(message) -> message
        _ -> "HTTP #{status}"
      end

    Fantastodo.Ai.Error.http(status, "OpenAI: " <> message)
  end
end
