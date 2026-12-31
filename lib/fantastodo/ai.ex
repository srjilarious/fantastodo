defmodule Fantastodo.Ai do
  @moduledoc """
  AI sorting: an LLM, called with the user's own Claude or OpenAI API key,
  turns one item into one or more items in the right lists and sections.

      "Add milk, eggs and bacon to the Target grocery list and Diet Coke,
       La Croix and deli meat to the Costco one"

  becomes six items in the Groceries list, three in its Target section
  and three in Costco.

  Sorting only runs when asked for: a capture made with the wand button
  (`capture/2`) or "AI sort" on an existing item (`request_sort/2`). The
  item is marked `ai_sort: :pending` straight away and
  `Fantastodo.Ai.SortWorker` does the work, so capture never waits on the
  LLM and never fails because of it. The first resulting item reuses the
  original (keeping its id and history); the rest are new. The model may
  only use lists and sections that already exist and that the user can
  edit; anything else stays where the item already was. If the sort fails,
  the item stays put, marked `:failed`, with the reason in its history.
  """
  require Logger

  alias Fantastodo.Accounts.{Scope, User}
  alias Fantastodo.Ai.{Anthropic, Error, OpenAI, SortWorker, Vault}
  alias Fantastodo.{DateText, QuickAdd, Todos}
  alias Fantastodo.Todos.Item

  @doc "Whether the user can use AI sorting (a provider and key are saved)."
  def enabled?(%Scope{user: user}), do: User.ai_configured?(user)

  @doc "The model used when the user hasn't named one (nil: they must)."
  def default_model(:anthropic), do: Anthropic.default_model()
  def default_model(_provider), do: nil

  @doc """
  The wand-button capture: adds `text` as it was said (no quick-add
  parsing, so the model sees every word) and queues an AI sort. It lands in
  `:list` (default: the Inbox) and `:section_id`, which is also where the
  items stay if the model names no list. Without AI sorting set up it falls
  back to a plain quick add with the same options, so a queued offline
  capture is never lost.

  Returns `{:ok, item, sorting?}` or `{:error, changeset}`.
  """
  def capture(%Scope{} = scope, text, options \\ []) do
    if enabled?(scope) do
      list = options[:list] || Todos.get_or_create_inbox(scope)
      attrs = %{"title" => String.trim(text)}

      with {:ok, item} <- Todos.create_item(scope, list, attrs, options[:section_id]),
           {:ok, item} <- request_sort(scope, item) do
        {:ok, %{item | list: list}, true}
      end
    else
      with {:ok, item} <- QuickAdd.add(scope, text, options), do: {:ok, item, false}
    end
  end

  @doc """
  Queues an AI sort of an item the scope can edit. Returns `{:ok, item}`
  (marked pending) or `{:error, :not_configured}`.
  """
  def request_sort(%Scope{user: user} = scope, %Item{} = item) do
    if enabled?(scope) do
      {:ok, item} = Todos.set_ai_sort(scope, item, :pending)
      Oban.insert!(SortWorker.new(%{"user_id" => user.id, "item_id" => item.id}))
      {:ok, item}
    else
      {:error, :not_configured}
    end
  end

  @doc """
  Sorts a pending item now (the worker's job). Returns `{:ok, items}` with
  every resulting item, `{:cancel, reason}` when the item is gone or no
  longer pending, or `{:error, Error.t()}`.
  """
  def sort(%Scope{user: user} = scope, item_id) do
    with {:ok, item} <- pending_item(scope, item_id),
         {:ok, api_key} <- api_key(user),
         places = Todos.editable_places(scope),
         true <- Enum.any?(places, &(&1.list.id == item.list_id)) || {:cancel, :not_editable},
         {:ok, answer} <- ask(user, api_key, prompt(scope, item, places)),
         {:ok, wanted} <- read_answer(answer) do
      {:ok, apply_answer(scope, item, wanted, places)}
    end
  end

  @doc """
  Marks the item's sort as failed and tells the user's devices. Called
  once the worker gives up.
  """
  def fail(%Scope{user: user} = scope, item_id, %Error{message: message}) do
    with {:ok, item} <- pending_item(scope, item_id) do
      Todos.set_ai_sort(scope, item, :failed, message)

      Fantastodo.Push.notify(user.id, %{
        "title" => "Couldn't sort \"#{String.slice(item.title, 0, 60)}\"",
        "body" => message,
        "url" => "/lists/#{item.list_id}/items/#{item.id}",
        "tag" => "ai-sort-#{item.id}"
      })
    end

    :ok
  end

  ## The request

  @system """
  You sort quick captures for a to-do and shopping-list app. The user typed or
  spoke a capture; split it into the separate things to do or buy and place
  each one in the right list and section.

  Rules:
  - One item per thing. "milk, eggs and bacon" is three items. A single task
    that mentions several things stays one item ("call Sam about the car and
    the insurance" is one task).
  - Titles are short, as the user would write them on a list, with the first
    letter capitalized. Leave list names, section names, dates and filler
    ("add", "remind me to", "put") out of the title.
  - Use only list_id and section_id values from the lists given. A section_id
    must belong to the item's list. Use null for section_id when no section
    of that list fits, and null for list_id when no list clearly fits (the
    item then stays where the capture is now). Never invent ids.
  - Names in the capture are loose: "the Target grocery list" can mean the
    Target section of a groceries list, and "the Costco one" refers back to
    the list just mentioned.
  - due_date (YYYY-MM-DD) only when the capture says when, worked out from
    today's date. due_time (24-hour HH:MM) only when a time is said. repeat
    is a short English phrase such as "every mon", "every 2 weeks" or "every
    month on the 1st" only when the capture asks for a repeat; otherwise
    null. Shopping and notes lists take no dates.
  - priority is 1 (urgent) to 3 only when the capture says how important it
    is; otherwise null.
  - quantity only for shopping lists when a count is said ("two cartons of
    milk" is "Milk", quantity 2); otherwise null.
  """

  @nullable_string %{"anyOf" => [%{"type" => "string"}, %{"type" => "null"}]}
  @nullable_integer %{"anyOf" => [%{"type" => "integer"}, %{"type" => "null"}]}

  @item_fields ~w(title list_id section_id due_date due_time repeat priority quantity)

  @schema %{
    "type" => "object",
    "additionalProperties" => false,
    "required" => ["items"],
    "properties" => %{
      "items" => %{
        "type" => "array",
        "items" => %{
          "type" => "object",
          "additionalProperties" => false,
          "required" => @item_fields,
          "properties" => %{
            "title" => %{"type" => "string"},
            "list_id" => @nullable_string,
            "section_id" => @nullable_string,
            "due_date" => @nullable_string,
            "due_time" => @nullable_string,
            "repeat" => @nullable_string,
            "priority" => @nullable_integer,
            "quantity" => @nullable_integer
          }
        }
      }
    }
  }

  @doc false
  def schema, do: @schema

  defp prompt(%Scope{user: user}, %Item{} = item, places) do
    today = User.today(user)
    names = Map.new(places, &{&1.list.id, &1.list})

    lists =
      Enum.map_join(places, "\n", fn %{list: list, sections: sections} ->
        head = "- #{path(list, names)} (#{kind_label(list)}) list_id=#{list.id}"

        Enum.join(
          [head | Enum.map(sections, &"    - section #{&1.name} section_id=#{&1.id}")],
          "\n"
        )
      end)

    current =
      case item.section do
        %{name: name} -> "#{item.list.name}, section #{name}"
        _ -> item.list.name
      end

    """
    Today is #{Calendar.strftime(today, "%A")}, #{Date.to_iso8601(today)}.

    Lists:
    #{lists}

    The capture is now in: #{current}.

    Capture:
    #{item.title}#{if item.body not in [nil, ""], do: "\n\n" <> item.body, else: ""}
    """
  end

  defp path(%{parent_id: nil} = list, _names), do: list.name

  defp path(list, names) do
    case Map.get(names, list.parent_id) do
      nil -> list.name
      parent -> path(parent, names) <> " / " <> list.name
    end
  end

  defp kind_label(%{inbox: true}), do: "inbox"
  defp kind_label(%{kind: :shopping}), do: "shopping list"
  defp kind_label(%{kind: :notes}), do: "notes"
  defp kind_label(%{kind: :checklist}), do: "checklist"
  defp kind_label(_), do: "tasks"

  defp ask(%User{ai_provider: :anthropic, ai_model: model}, key, prompt),
    do: Anthropic.complete(key, blank_to_nil(model), @system, prompt, @schema)

  defp ask(%User{ai_provider: :openai, ai_model: model}, key, prompt) do
    case blank_to_nil(model) do
      nil ->
        {:error, %Error{kind: :not_configured, message: "Choose an OpenAI model in Settings."}}

      model ->
        OpenAI.complete(key, model, @system, prompt, @schema)
    end
  end

  defp ask(_user, _key, _prompt),
    do: {:error, %Error{kind: :not_configured, message: "AI sorting isn't set up."}}

  defp api_key(%User{ai_api_key_encrypted: encrypted}) do
    case encrypted && Vault.decrypt(encrypted) do
      {:ok, key} ->
        {:ok, key}

      _ ->
        {:error,
         %Error{
           kind: :not_configured,
           message: "The saved API key can't be read; enter it again in Settings."
         }}
    end
  end

  defp pending_item(scope, item_id) do
    case Todos.get_item!(scope, item_id) do
      %Item{ai_sort: :pending} = item -> {:ok, item}
      _ -> {:cancel, :not_pending}
    end
  rescue
    Ecto.NoResultsError -> {:cancel, :gone}
  end

  defp read_answer(%{"items" => [_ | _] = items}) do
    items
    |> Enum.filter(&(is_map(&1) and is_binary(&1["title"]) and String.trim(&1["title"]) != ""))
    |> case do
      [] -> {:error, %Error{kind: :invalid, message: "The AI returned no items."}}
      items -> {:ok, items}
    end
  end

  defp read_answer(_), do: {:error, %Error{kind: :invalid, message: "The AI returned no items."}}

  ## Applying the answer

  defp apply_answer(scope, %Item{} = original, [first | rest], places) do
    today = User.today(scope.user)
    lists = Map.new(places, &{&1.list.id, &1})
    here = {Map.fetch!(lists, original.list_id), original.section_id}

    first_item = reuse_original(scope, original, first, place(first, lists, here), today)

    created =
      Enum.flat_map(rest, fn wanted ->
        {%{list: list}, section_id} = place(wanted, lists, here)
        attrs = attrs(wanted, list, today)

        result =
          if list.kind == :shopping,
            do: Todos.add_shopping_item(scope, list, attrs, section_id),
            else: Todos.create_item(scope, list, attrs, section_id)

        case result do
          {:ok, item} ->
            [item]

          {:error, changeset} ->
            Logger.warning(
              "AI sort: couldn't create #{inspect(wanted)}: #{inspect(changeset.errors)}"
            )

            []
        end
      end)

    [first_item | created]
  end

  # The first item keeps the original's id and history: it's edited (only
  # the fields the model set, so a due date the user typed survives) and
  # moved if it belongs elsewhere.
  defp reuse_original(scope, original, wanted, {%{list: list}, section_id}, today) do
    {:ok, item} = Todos.set_ai_sort(scope, original, nil)

    item =
      if item.list_id != list.id or item.section_id != section_id do
        {:ok, moved} = Todos.move_item(scope, item, list.id, section_id)
        moved
      else
        item
      end

    case Todos.update_item(scope, item, attrs(wanted, list, today)) do
      {:ok, item} ->
        item

      {:error, changeset} ->
        Logger.warning("AI sort: couldn't update #{item.id}: #{inspect(changeset.errors)}")
        item
    end
  end

  # The list and section the model chose, if they're real and editable. With
  # no usable list, the item stays where the capture is (in its section,
  # unless the model picked another section of that list). A section must
  # belong to the list.
  defp place(wanted, lists, {here, here_section_id}) do
    case Map.fetch(lists, wanted["list_id"]) do
      {:ok, place} ->
        {place, section_in(place, wanted["section_id"])}

      :error ->
        {here, section_in(here, wanted["section_id"]) || here_section_id}
    end
  end

  defp section_in(%{sections: sections}, section_id) do
    if Enum.any?(sections, &(&1.id == section_id)), do: section_id
  end

  defp attrs(wanted, list, today) do
    dated? = list.kind not in [:shopping, :notes]

    %{"title" => String.trim(wanted["title"])}
    |> put_if("priority", wanted["priority"], &(&1 in 1..4))
    |> put_if("quantity", wanted["quantity"], &(list.kind == :shopping and &1 in 1..999))
    |> put_due(wanted, dated?, today)
  end

  defp put_due(attrs, _wanted, false, _today), do: attrs

  defp put_due(attrs, wanted, true, today) do
    due_date =
      case Date.from_iso8601(wanted["due_date"] || "") do
        {:ok, date} -> date
        _ -> nil
      end

    due_time =
      case due_date && Time.from_iso8601((wanted["due_time"] || "") <> ":00") do
        {:ok, time} -> time
        _ -> nil
      end

    attrs =
      attrs
      |> put_if("due_date", due_date, & &1)
      |> put_if("due_time", due_time, & &1)

    case is_binary(wanted["repeat"]) &&
           DateText.parse_recurrence(wanted["repeat"], due_date || today) do
      {:ok, rule, time} ->
        attrs
        |> Map.put("recurrence", rule)
        |> put_if("due_time", !Map.has_key?(attrs, "due_time") && time, & &1)

      _ ->
        attrs
    end
  end

  defp put_if(attrs, key, value, keep?) do
    if value not in [nil, false] and keep?.(value), do: Map.put(attrs, key, value), else: attrs
  end

  ## HTTP helpers for the provider modules

  @doc false
  def post(url, headers, body) do
    options =
      [headers: headers, json: body, receive_timeout: 90_000, retry: false]
      |> Keyword.merge(Application.get_env(:fantastodo, :ai_req_options, []))

    Req.post(url, options)
  end

  @doc false
  def decode_json(text) do
    case Jason.decode(text) do
      {:ok, %{} = map} -> {:ok, map}
      _ -> {:error, %Error{kind: :invalid, message: "The AI's answer wasn't valid JSON."}}
    end
  end

  defp blank_to_nil(value) when value in [nil, ""], do: nil
  defp blank_to_nil(value), do: value
end
