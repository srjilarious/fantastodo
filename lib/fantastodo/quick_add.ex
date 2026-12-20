defmodule Fantastodo.QuickAdd do
  @moduledoc """
  The quick-add line shared by the web page and the API:

      "Pay rent every 1st at 9am p1 #home /bills"
      "Milk x3 #groceries"

  `#list` and `/section` tags pick where the item goes, "p1".."p4" sets the
  priority, "x3" the quantity in shopping lists, and a trailing date, time
  or repeat phrase the due date.
  """
  alias Fantastodo.{DateText, Todos}
  alias Fantastodo.Accounts.{Scope, User}

  @doc """
  Adds an item from a quick-add line. Options:

    * `:list` - where it goes without a `#tag` (default: the Inbox)
    * `:section_id` - section within that list, if no tag moved it
    * `:today` - the user's date (default: computed from their timezone)
    * `:default_due` - due date when the text has none (the Today view)

  Returns `{:ok, item}` with the list preloaded, or `{:error, changeset}`.
  """
  def add(%Scope{} = scope, text, options \\ []) do
    today = options[:today] || User.today(scope.user)
    default_list = options[:list] || Todos.get_or_create_inbox(scope)
    {text, tags} = take_tags(String.trim(text))

    list = (tags.list && Todos.find_list_by_tag(scope, tags.list)) || default_list

    section_id =
      cond do
        tags.section ->
          case Todos.find_section_by_tag(scope, list, tags.section) do
            nil -> nil
            section -> section.id
          end

        list.id == default_list.id ->
          options[:section_id]

        true ->
          nil
      end

    attrs = parse(text, list.kind, today)

    attrs =
      if options[:default_due] && not Map.has_key?(attrs, "due_date"),
        do: Map.put(attrs, "due_date", options[:default_due]),
        else: attrs

    result =
      if list.kind == :shopping,
        do: Todos.add_shopping_item(scope, list, attrs, section_id),
        else: Todos.create_item(scope, list, attrs, section_id)

    case result do
      {:ok, item} -> {:ok, %{item | list: list}}
      error -> error
    end
  end

  @doc """
  Splits "#list" and "/section" words off a quick-add line:
  `{rest_of_text, %{list: "groceries" | nil, section: "costco" | nil}}`.
  If nothing else is left, the text is kept as it is.
  """
  def take_tags(text) do
    {tags, words} =
      text
      |> String.split()
      |> Enum.split_with(&Regex.match?(~r/^[#\/][^\s#\/]+$/u, &1))

    if words == [] do
      {text, %{list: nil, section: nil}}
    else
      find = fn prefix ->
        Enum.find_value(tags, fn tag ->
          if String.starts_with?(tag, prefix), do: String.slice(tag, 1..-1//1)
        end)
      end

      {Enum.join(words, " "), %{list: find.("#"), section: find.("/")}}
    end
  end

  @priority_flag ~r/^p([1-4])$/i
  @quantity_flag ~r/^(?:[x×](\d{1,3})|(\d{1,3})[x×])$/iu

  @doc """
  Reads a quick-add line. A "p1".."p4" word sets the priority. In shopping
  lists, "x3" or "3x" sets the quantity. Those words are removed from the
  title (unless nothing else is left). With `today`, a trailing date, time
  or repeat phrase ("tomorrow at 9am", "every mon") sets the due date and
  recurrence (not in shopping or notes lists).
  """
  def parse(text, kind \\ :tasks, today \\ nil) do
    flag? = fn word ->
      Regex.match?(@priority_flag, word) or
        (kind == :shopping and Regex.match?(@quantity_flag, word))
    end

    {flags, words} = text |> String.split() |> Enum.split_with(flag?)
    title = if words == [], do: String.trim(text), else: Enum.join(words, " ")

    {title, date_attrs} =
      if today && kind not in [:shopping, :notes],
        do: DateText.extract(title, today),
        else: {title, %{}}

    Enum.reduce(flags, Map.put(date_attrs, "title", title), fn word, attrs ->
      case Regex.run(@priority_flag, word) do
        [_, priority] ->
          Map.put(attrs, "priority", String.to_integer(priority))

        nil ->
          [_ | groups] = Regex.run(@quantity_flag, word)
          quantity = groups |> Enum.reject(&(&1 == "")) |> hd() |> String.to_integer()
          Map.put(attrs, "quantity", max(quantity, 1))
      end
    end)
  end
end
