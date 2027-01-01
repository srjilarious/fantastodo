defmodule Fantastodo.Themes do
  @moduledoc """
  The color themes a person can choose from: Squeekwheel's set plus two from
  glyphwire. Each person picks one light and one dark theme; the
  System/Light/Dark toggle (per browser or phone) chooses between them.

  The ids are daisyUI theme names defined in `assets/css/app.css`; the
  Android app has the same palettes in `ui/theme/Palettes.kt`.
  """

  @themes [
    %{id: "light", name: "Fantastodo Light", mode: :light},
    %{id: "solarized-light", name: "Solarized Light", mode: :light},
    %{id: "catppuccin-latte", name: "Catppuccin Latte", mode: :light},
    %{id: "vscode-light", name: "VS Code Light", mode: :light},
    %{id: "dark", name: "Fantastodo Dark", mode: :dark},
    %{id: "solarized-dark", name: "Solarized Dark", mode: :dark},
    %{id: "tokyo-night", name: "Tokyo Night", mode: :dark},
    %{id: "cobalt", name: "Cobalt", mode: :dark},
    %{id: "vscode-dark", name: "VS Code Dark", mode: :dark},
    %{id: "github-dark", name: "GitHub Dark", mode: :dark},
    %{id: "gruvbox-dark", name: "Gruvbox Dark", mode: :dark}
  ]

  def all, do: @themes

  def light, do: Enum.filter(@themes, &(&1.mode == :light))
  def dark, do: Enum.filter(@themes, &(&1.mode == :dark))

  def light_ids, do: Enum.map(light(), & &1.id)
  def dark_ids, do: Enum.map(dark(), & &1.id)

  def default_light, do: "light"
  def default_dark, do: "dark"
end
