defmodule Fantastodo.Markdown do
  @moduledoc """
  Renders item bodies (markdown) to sanitized HTML. Options follow
  squeekwheel's renderer.
  """

  @options [
    extension: [
      strikethrough: true,
      table: true,
      autolink: true,
      tasklist: true,
      shortcodes: true
    ],
    parse: [relaxed_autolinks: true],
    render: [hardbreaks: true],
    syntax_highlight: nil,
    sanitize: MDEx.Document.default_sanitize_options()
  ]

  def to_html(nil), do: ""
  def to_html(""), do: ""
  def to_html(markdown) when is_binary(markdown), do: MDEx.to_html!(markdown, @options)
end
