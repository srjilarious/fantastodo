defmodule Fantastodo.Accounts.User do
  use Ecto.Schema
  import Ecto.Changeset

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "users" do
    field :email, :string
    field :password, :string, virtual: true, redact: true
    field :hashed_password, :string, redact: true
    field :confirmed_at, :utc_datetime
    field :display_name, :string
    field :timezone, :string
    field :status_cycle, Ecto.Enum, values: [:todo_done, :todo_progress_done], default: :todo_done
    field :auto_reminder_minutes, :integer, default: 0
    field :light_theme, :string, default: "light"
    field :dark_theme, :string, default: "dark"
    field :ai_provider, Ecto.Enum, values: [:anthropic, :openai]
    field :ai_model, :string
    field :ai_api_key_encrypted, :binary, redact: true
    field :ai_api_key, :string, virtual: true, redact: true
    field :authenticated_at, :utc_datetime, virtual: true

    timestamps(type: :utc_datetime)
  end

  @doc """
  A user changeset for registering or changing the email.

  It requires the email to change otherwise an error is added.

  ## Options

    * `:validate_unique` - Set to false if you don't want to validate the
      uniqueness of the email, useful when displaying live validations.
      Defaults to `true`.
  """
  def email_changeset(user, attrs, opts \\ []) do
    user
    |> cast(attrs, [:email])
    |> validate_email(opts)
  end

  defp validate_email(changeset, opts) do
    changeset =
      changeset
      |> validate_required([:email])
      |> validate_format(:email, ~r/^[^@,;\s]+@[^@,;\s]+$/,
        message: "must have the @ sign and no spaces"
      )
      |> validate_length(:email, max: 160)

    if Keyword.get(opts, :validate_unique, true) do
      changeset
      |> unsafe_validate_unique(:email, Fantastodo.Repo)
      |> unique_constraint(:email)
      |> validate_email_changed()
    else
      changeset
    end
  end

  defp validate_email_changed(changeset) do
    if get_field(changeset, :email) && get_change(changeset, :email) == nil do
      add_error(changeset, :email, "did not change")
    else
      changeset
    end
  end

  @doc """
  A user changeset for changing the password.

  It is important to validate the length of the password, as long passwords may
  be very expensive to hash for certain algorithms.

  ## Options

    * `:hash_password` - Hashes the password so it can be stored securely
      in the database and ensures the password field is cleared to prevent
      leaks in the logs. If password hashing is not needed and clearing the
      password field is not desired (like when using this changeset for
      validations on a LiveView form), this option can be set to `false`.
      Defaults to `true`.
  """
  def password_changeset(user, attrs, opts \\ []) do
    user
    |> cast(attrs, [:password])
    |> validate_confirmation(:password, message: "does not match password")
    |> validate_password(opts)
  end

  defp validate_password(changeset, opts) do
    changeset
    |> validate_required([:password])
    |> validate_length(:password, min: 12, max: 72)
    # Examples of additional password validation:
    # |> validate_format(:password, ~r/[a-z]/, message: "at least one lower case character")
    # |> validate_format(:password, ~r/[A-Z]/, message: "at least one upper case character")
    # |> validate_format(:password, ~r/[!?@#$%^&*_0-9]/, message: "at least one digit or punctuation character")
    |> maybe_hash_password(opts)
  end

  defp maybe_hash_password(changeset, opts) do
    hash_password? = Keyword.get(opts, :hash_password, true)
    password = get_change(changeset, :password)

    if hash_password? && password && changeset.valid? do
      changeset
      # If using Bcrypt, then further validate it is at most 72 bytes long
      |> validate_length(:password, max: 72, count: :bytes)
      # Hashing could be done with `Ecto.Changeset.prepare_changes/2`, but that
      # would keep the database transaction open longer and hurt performance.
      |> put_change(:hashed_password, Bcrypt.hash_pwd_salt(password))
      |> delete_change(:password)
    else
      changeset
    end
  end

  @doc """
  A changeset for the user's own preferences: display name, timezone,
  status bubble behavior, automatic reminders and the light and dark
  themes (`Fantastodo.Themes`).
  """
  def preferences_changeset(user, attrs) do
    user
    |> cast(attrs, [
      :display_name,
      :timezone,
      :status_cycle,
      :auto_reminder_minutes,
      :light_theme,
      :dark_theme
    ])
    |> validate_inclusion(:light_theme, Fantastodo.Themes.light_ids())
    |> validate_inclusion(:dark_theme, Fantastodo.Themes.dark_ids())
    |> validate_length(:display_name, max: 80)
    |> validate_number(:auto_reminder_minutes,
      greater_than_or_equal_to: 0,
      less_than_or_equal_to: 24 * 60
    )
    |> validate_change(:timezone, fn :timezone, tz ->
      if Tzdata.zone_exists?(tz), do: [], else: [timezone: "is not a known timezone"]
    end)
  end

  @doc """
  A changeset for AI sorting: the provider, an optional model name (blank
  uses the provider's default) and the API key. A blank `ai_api_key` keeps
  the saved key; a new one is stored encrypted (`Fantastodo.Ai.Vault`).
  """
  def ai_changeset(user, attrs) do
    user
    |> cast(attrs, [:ai_provider, :ai_model, :ai_api_key])
    |> update_change(:ai_model, &String.trim/1)
    |> update_change(:ai_api_key, &String.trim/1)
    |> validate_length(:ai_model, max: 100)
    |> validate_length(:ai_api_key, max: 500)
    |> validate_required([:ai_provider])
    |> validate_openai_model()
    |> encrypt_ai_key()
    |> validate_required([:ai_api_key_encrypted], message: "enter an API key")
  end

  # OpenAI has no default model here; Claude falls back to one.
  defp validate_openai_model(changeset) do
    if get_field(changeset, :ai_provider) == :openai,
      do: validate_required(changeset, [:ai_model], message: "name an OpenAI model"),
      else: changeset
  end

  defp encrypt_ai_key(changeset) do
    case get_change(changeset, :ai_api_key) do
      key when is_binary(key) and key != "" ->
        put_change(changeset, :ai_api_key_encrypted, Fantastodo.Ai.Vault.encrypt(key))

      _ ->
        changeset
    end
  end

  @doc "Whether the user has saved an API key for AI sorting."
  def ai_configured?(%__MODULE__{ai_provider: provider, ai_api_key_encrypted: key}),
    do: provider != nil and is_binary(key)

  @doc """
  The timezone to read due dates in. Falls back to UTC until one is set.
  """
  def timezone(%__MODULE__{timezone: tz}) when is_binary(tz), do: tz
  def timezone(_user), do: "Etc/UTC"

  @doc "The name to show: the display name, or the email's local part."
  def display_name(%__MODULE__{display_name: name}) when is_binary(name) and name != "", do: name
  def display_name(%__MODULE__{email: email}), do: email |> String.split("@") |> hd()

  @doc "Today's date in the user's timezone."
  def today(user), do: user |> timezone() |> DateTime.now!() |> DateTime.to_date()

  @doc """
  Confirms the account by setting `confirmed_at`.
  """
  def confirm_changeset(user) do
    now = DateTime.utc_now(:second)
    change(user, confirmed_at: now)
  end

  @doc """
  Verifies the password.

  If there is no user or the user doesn't have a password, we call
  `Bcrypt.no_user_verify/0` to avoid timing attacks.
  """
  def valid_password?(%Fantastodo.Accounts.User{hashed_password: hashed_password}, password)
      when is_binary(hashed_password) and byte_size(password) > 0 do
    Bcrypt.verify_pass(password, hashed_password)
  end

  def valid_password?(_, _) do
    Bcrypt.no_user_verify()
    false
  end
end
