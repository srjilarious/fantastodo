defmodule Fantastodo.Sharing.Notifier do
  @moduledoc "Emails about shared lists."
  import Swoosh.Email

  alias Fantastodo.Mailer

  defp deliver(recipient, subject, body) do
    email =
      new()
      |> to(recipient)
      |> from(Application.fetch_env!(:fantastodo, :mail_from))
      |> subject(subject)
      |> text_body(body)

    email =
      case Application.get_env(:fantastodo, :mail_reply_to) do
        nil -> email
        address -> reply_to(email, address)
      end

    with {:ok, _metadata} <- Mailer.deliver(email), do: {:ok, email}
  end

  @doc "Tells an existing user a list was shared with them."
  def deliver_shared(email, list_name, inviter_name, url) do
    deliver(email, "#{inviter_name} shared \"#{list_name}\" with you", """
    #{inviter_name} shared the list "#{list_name}" with you on Fantastodo.

    Open it here:

    #{url}
    """)
  end

  @doc "Invites someone without an account to a shared list."
  def deliver_invite(email, list_name, inviter_name, url) do
    deliver(email, "#{inviter_name} invited you to \"#{list_name}\"", """
    #{inviter_name} wants to share the list "#{list_name}" with you on Fantastodo.

    Accept the invite (you can create an account first):

    #{url}

    If you weren't expecting this, you can ignore this email.
    """)
  end
end
