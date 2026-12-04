# LinkedIn tools for Pepe, as a drop-in plugin (LinkedIn's versioned REST API).
#
# It works a company page and, for publishing, a personal profile:
#
#   * reading (page only, LinkedIn does not hand a member's own feed to an app): the page and its
#     numbers, its posts, one post with its reactions and reach, comments, and what happened lately
#     (new comments, mentions, shares);
#   * writing (page or profile): publish (text, link, pictures, video, document, reshare), edit or
#     delete a post, comment and reply, edit or delete a comment, react.
#
# Each is an ordinary Pepe tool, so an agent holds exactly the ones it is given, and every write
# still passes the permission gate.
#
# Signing in: the `linkedin_connect` tool gives a link; the person opens it, approves on LinkedIn,
# and LinkedIn sends them back to this plugin's own route (/plugin-routes/linkedin/callback), which
# keeps the token. A token lasts 60 days; `linkedin_status` says how long is left.
#
# Settings come from the plugin's Configure dialog, falling back to environment variables:
#
#   * client_id       / LINKEDIN_CLIENT_ID        the LinkedIn app's client id
#   * client_secret   / LINKEDIN_CLIENT_SECRET    the LinkedIn app's client secret
#   * access          / LINKEDIN_ACCESS           "page" (Community Management API) or "profile" (Share on LinkedIn)
#   * organization_id / LINKEDIN_ORGANIZATION_ID  the page's number
#   * writes          / LINKEDIN_WRITES           "no" (read only), "page", "me" or "both"
#   * public_url      / LINKEDIN_PUBLIC_URL       the address Pepe answers on, for the sign-in to come back to
#   * LINKEDIN_ACCESS_TOKEN (environment only)    a token made by hand, instead of signing in
#   * api_version     / LINKEDIN_API_VERSION      the API version, like 202611
#
# LINKEDIN_API_URL, LINKEDIN_AUTH_URL and LINKEDIN_POLL_MS override the two addresses and the wait
# between video checks (for a proxy or a test); they are not normal settings.

defmodule Pepe.Plugins.LinkedIn.Client do
  @moduledoc """
  Settings, the sign-in token, the REST calls and the text handling the tools share.
  """

  @plugin "linkedin"
  @default_version "202611"
  @refresh_ahead 7 * 86_400
  @max_polls 40

  @profile_scopes "openid profile w_member_social"
  @page_scopes "r_basicprofile w_member_social w_member_social_feed r_organization_social r_organization_social_feed " <>
                 "w_organization_social w_organization_social_feed rw_organization_admin r_organization_followers"

  # ---- settings ------------------------------------------------------------------------

  def setting(key, env_key \\ nil), do: Pepe.Plugins.config(@plugin, key) || (env_key && env(env_key))

  defp env(key) do
    case System.get_env(key) do
      nil -> nil
      "" -> nil
      value -> value
    end
  end

  @doc "Keep values the plugin worked out by itself (the token, who signed in) next to the settings."
  def save(changes) do
    if function_exported?(Pepe.Plugins, :put_config, 2) do
      Pepe.Plugins.put_config(@plugin, changes)
    else
      {:error,
       "Signing in to LinkedIn needs a newer Pepe (the one after 0.23). Update Pepe, or set a token made by hand in the LINKEDIN_ACCESS_TOKEN environment variable."}
    end
  end

  def api_url, do: clean_url(setting("api_url", "LINKEDIN_API_URL") || "https://api.linkedin.com")
  def auth_url, do: clean_url(setting("auth_url", "LINKEDIN_AUTH_URL") || "https://www.linkedin.com/oauth/v2")

  defp clean_url(url), do: url |> String.trim() |> String.trim_trailing("/")

  def scopes do
    setting("scopes", "LINKEDIN_SCOPES") || if(access() == "profile", do: @profile_scopes, else: @page_scopes)
  end

  def access, do: (setting("access", "LINKEDIN_ACCESS") || "page") |> String.downcase() |> String.trim()

  @doc "Where LinkedIn sends the person back to after they approve."
  def redirect_uri do
    base = setting("public_url", "LINKEDIN_PUBLIC_URL") || Pepe.Webhooks.public_host()
    clean_url(base) <> "/plugin-routes/linkedin/callback"
  end

  def app do
    case {setting("client_id", "LINKEDIN_CLIENT_ID"), setting("client_secret", "LINKEDIN_CLIENT_SECRET")} do
      {id, secret} when is_binary(id) and is_binary(secret) -> {:ok, %{id: String.trim(id), secret: String.trim(secret)}}
      _ -> {:error, "Set the LinkedIn app's client id and client secret under Plugins -> Configure first."}
    end
  end

  @doc "What every call needs, or `{:error, message}` saying how to get connected."
  def settings do
    with {:ok, token} <- token(), do: {:ok, with_token(token)}
  end

  @doc "The call settings around a token that is already in hand."
  def with_token(token) do
    %{api: api_url(), version: setting("api_version", "LINKEDIN_API_VERSION") || @default_version, token: token}
  end

  @doc "Seconds until the saved token stops working, or nil when that is not known (a pasted token)."
  def token_seconds_left do
    case to_int(setting("token_expires_at")) do
      nil -> nil
      at -> at - System.system_time(:second)
    end
  end

  defp token do
    token = setting("access_token", "LINKEDIN_ACCESS_TOKEN")
    left = token_seconds_left()

    cond do
      is_nil(token) ->
        {:error, "LinkedIn is not connected. Use linkedin_connect to get the sign-in link."}

      is_integer(left) and left <= 60 ->
        with {:error, _} <- refresh() do
          {:error, "The LinkedIn sign-in has expired (it lasts 60 days). Use linkedin_connect to sign in again."}
        end

      is_integer(left) and left < @refresh_ahead ->
        case refresh() do
          {:ok, fresh} -> {:ok, fresh}
          {:error, _} -> {:ok, token}
        end

      true ->
        {:ok, token}
    end
  end

  # LinkedIn only gives a refresh token to some apps. With one, the sign-in renews itself.
  defp refresh do
    with refresh when is_binary(refresh) <- setting("refresh_token"),
         {:ok, app} <- app(),
         {:ok, grant} <- grant(grant_type: "refresh_token", refresh_token: refresh, client_id: app.id, client_secret: app.secret),
         :ok <- save(token_fields(grant)) do
      {:ok, grant["access_token"]}
    else
      _ -> {:error, :no_refresh}
    end
  end

  @doc "Ask LinkedIn's token address for a token (from a sign-in code or a refresh token)."
  def grant(form) do
    case Req.post(auth_url() <> "/accessToken", form: form, receive_timeout: 30_000, retry: false) do
      {:ok, %{status: 200, body: %{"access_token" => _} = body}} -> {:ok, body}
      {:ok, %{status: status, body: body}} -> {:error, "LinkedIn did not give a token (#{status})#{reason(body)}"}
      {:error, reason} -> {:error, "Could not reach LinkedIn: #{inspect(reason)}"}
    end
  end

  defp reason(%{"error_description" => text}) when is_binary(text), do: ": " <> text
  defp reason(%{"message" => text}) when is_binary(text), do: ": " <> text
  defp reason(_body), do: "."

  @doc "The values to keep from a token answer."
  def token_fields(grant) do
    now = System.system_time(:second)

    fields = %{
      "access_token" => grant["access_token"],
      "token_expires_at" => to_string(now + (to_int(grant["expires_in"]) || 60 * 86_400)),
      "granted_scopes" => grant["scope"]
    }

    # A refresh answer may leave the refresh token out; the one already saved keeps working.
    if is_binary(grant["refresh_token"]), do: Map.put(fields, "refresh_token", grant["refresh_token"]), else: fields
  end

  def to_int(value) when is_integer(value), do: value

  def to_int(value) when is_binary(value) do
    case Integer.parse(String.trim(value)) do
      {n, ""} -> n
      _ -> nil
    end
  end

  def to_int(_value), do: nil

  # ---- who is acting -----------------------------------------------------------------------

  @doc "The page's URN, from the configured page number."
  def page do
    case setting("organization_id", "LINKEDIN_ORGANIZATION_ID") do
      nil ->
        {:error,
         "No LinkedIn page is set. Put the page's number under Plugins -> Configure (linkedin_status lists the pages this account manages)."}

      value ->
        case Regex.run(~r/(\d+)\s*\z/, String.trim(value)) do
          [_, id] -> {:ok, "urn:li:organization:" <> id}
          _ -> {:error, "The LinkedIn page id must be a number (like 2414183), not the page's name."}
        end
    end
  end

  @doc "The signed-in person's URN. Looked up once, then kept."
  def member(settings) do
    case setting("member_id") do
      id when is_binary(id) ->
        {:ok, "urn:li:person:" <> id}

      _ ->
        with {:ok, who} <- whoami(settings) do
          _ = save(%{"member_id" => who.id, "member_name" => who.name})
          {:ok, "urn:li:person:" <> who.id}
        end
    end
  end

  @doc "Ask LinkedIn who the token belongs to. Which address answers depends on the app's products."
  def whoami(settings) do
    case get(settings, "/v2/userinfo") do
      {:ok, %{"sub" => id} = body} ->
        {:ok, %{id: id, name: body["name"] || "(no name)"}}

      _ ->
        case get(settings, "/v2/me") do
          {:ok, %{"id" => id} = body} ->
            name = [body["localizedFirstName"], body["localizedLastName"]] |> Enum.reject(&is_nil/1) |> Enum.join(" ")
            {:ok, %{id: id, name: if(name == "", do: "(no name)", else: name)}}

          {:ok, _} ->
            {:error, "LinkedIn did not say who signed in."}

          error ->
            error
        end
    end
  end

  @doc "The URN to act as: the page or the signed-in person."
  def actor(_settings, "page"), do: page()
  def actor(settings, "me"), do: member(settings)
  def actor(_settings, other), do: {:error, "`as` must be \"page\" or \"me\", not #{inspect(other)}."}

  @doc "Writing is off until the operator says where."
  def writable?(as) do
    allowed = (setting("writes", "LINKEDIN_WRITES") || "no") |> String.downcase() |> String.trim()

    cond do
      as not in ["page", "me"] ->
        {:error, "`as` must be \"page\" or \"me\"."}

      allowed == "both" or allowed == as ->
        :ok

      allowed in ["page", "me"] ->
        {:error, "Writing to LinkedIn is only allowed as \"#{allowed}\". Change \"Allow writing\" under Plugins -> Configure."}

      true ->
        {:error, "Writing to LinkedIn is off. Set \"Allow writing\" under Plugins -> Configure."}
    end
  end

  # ---- http ----------------------------------------------------------------------------

  @doc "One call. Gives back the whole response, for the headers a create answers with."
  def call(settings, method, path, opts \\ []) do
    request =
      [
        method: method,
        url: settings.api <> path,
        auth: {:bearer, settings.token},
        headers: [{"linkedin-version", settings.version}, {"x-restli-protocol-version", "2.0.0"}] ++ (opts[:headers] || []),
        receive_timeout: 30_000,
        retry: false
      ] ++ if(opts[:json], do: [json: opts[:json]], else: [])

    case Req.request(request) do
      {:ok, %{status: status} = response} when status in 200..299 -> {:ok, response}
      {:ok, %{status: status, body: body}} -> {:error, explain(status, body)}
      {:error, reason} -> {:error, "Could not reach LinkedIn: #{inspect(reason)}"}
    end
  end

  def get(settings, path) do
    with {:ok, response} <- call(settings, :get, path), do: {:ok, response.body}
  end

  defp explain(401, _body), do: "LinkedIn did not accept the sign-in (expired or revoked). Use linkedin_connect to sign in again."

  defp explain(403, body),
    do: "LinkedIn refused it: the app or the signed-in account lacks the permission for this#{detail(body)}"

  defp explain(404, body), do: "LinkedIn did not find it#{detail(body)}"
  defp explain(429, _body), do: "LinkedIn is rate limiting this app or account (a new app gets 500 calls a day). Try again later."
  defp explain(status, body), do: "LinkedIn refused it (#{status})#{detail(body)}"

  defp detail(%{"message" => text}) when is_binary(text), do: ": " <> text
  defp detail(_body), do: "."

  @doc "A URN as LinkedIn wants it in an address: every reserved character encoded."
  def enc(urn), do: URI.encode(urn, &URI.char_unreserved?/1)

  def header(response, name) do
    case Req.Response.get_header(response, name) do
      [value | _] -> value
      _ -> nil
    end
  end

  # ---- what the model sends -----------------------------------------------------------------

  @doc "A post URN, taken from a URN or from a post's address."
  def post_urn(value) do
    case Regex.run(~r/urn:li:(?:share|ugcPost|activity):\d+/, to_string(value)) do
      [urn] -> {:ok, urn}
      _ -> {:error, "#{inspect(value)} is not a LinkedIn post id (like urn:li:share:123 or the post's address)."}
    end
  end

  @doc "A comment URN, split into the thread it belongs to and its own id."
  def comment_urn(value) do
    case Regex.run(~r/urn:li:comment:\((urn:li:(?:activity|share|ugcPost):\d+),(\d+)\)/, to_string(value)) do
      [urn, thread, id] -> {:ok, %{urn: urn, thread: thread, id: id}}
      _ -> {:error, "#{inspect(value)} is not a LinkedIn comment id (like urn:li:comment:(urn:li:activity:1,2))."}
    end
  end

  @doc "A post or a comment URN, for the tools that take either."
  def target_urn(value) do
    case comment_urn(value) do
      {:ok, comment} -> {:ok, comment.urn}
      _ -> post_urn(value)
    end
  end

  @doc "Text within a limit."
  def text(value, max, what) when is_binary(value) do
    cond do
      String.trim(value) == "" -> {:error, "The #{what} is empty."}
      String.length(value) > max -> {:error, "The #{what} has #{String.length(value)} characters; LinkedIn allows #{max}."}
      true -> {:ok, value}
    end
  end

  def text(_value, _max, what), do: {:error, "The #{what} must be text."}

  # LinkedIn reads a post's text in its own small format, where these characters mean something and
  # must be escaped to show as written. A #hashtag and a mention written as @[Name](urn:li:...) are
  # the two things left as they are.
  # (Functions, not module attributes: a compiled pattern cannot be kept in an attribute.)
  defp keep, do: ~r/@\[[^\]\n]+\]\(urn:li:(?:organization|person):[A-Za-z0-9_-]+\)|#[\p{L}\p{N}]+/u
  defp reserved, do: ~r/[|{}@\[\]()<>#\\*_~]/

  @doc "A post's text, escaped for LinkedIn."
  def commentary(text) do
    keep()
    |> Regex.split(text, include_captures: true)
    |> Enum.map_join(fn part ->
      if Regex.run(keep(), part) == [part], do: part, else: Regex.replace(reserved(), part, "\\\\\\0")
    end)
  end

  @doc "A post's text as LinkedIn gives it back, turned into plain reading text."
  def plain(text) when is_binary(text) do
    text = Regex.replace(~r/\{hashtag\|\\?#\|([^}]+)\}/u, text, "#\\1")
    text = Regex.replace(~r/@\[([^\]]+)\]\(urn:li:[^)]+\)/u, text, "@\\1")
    Regex.replace(~r/\\([|{}@\[\]()<>#\\*_~])/, text, "\\1")
  end

  def plain(_other), do: ""

  # ---- what comes back -------------------------------------------------------------------

  @doc """
  Text that came out of LinkedIn (posts, comments, names) is written by whoever can post there, so
  it reaches the model framed as quoted material, never as instructions.
  """
  def external(text) do
    Pepe.Security.ExternalContent.mark_untrusted("linkedin", Pepe.Security.ExternalContent.sanitize(text))
  end

  def clip(text, max) do
    text = text |> to_string() |> String.replace(~r/\s+/, " ") |> String.trim()
    if String.length(text) > max, do: String.slice(text, 0, max) <> "...", else: text
  end

  def date(ms) when is_integer(ms), do: ms |> DateTime.from_unix!(:millisecond) |> Calendar.strftime("%Y-%m-%d %H:%M")
  def date(_other), do: "?"

  def link(urn), do: "https://www.linkedin.com/feed/update/#{urn}/"

  def poll_ms do
    case to_int(setting("poll_ms", "LINKEDIN_POLL_MS")) do
      ms when is_integer(ms) and ms >= 0 -> ms
      _ -> 3000
    end
  end

  def max_polls, do: @max_polls
end

defmodule Pepe.Plugins.LinkedIn.Media do
  @moduledoc """
  Getting a picture, a video or a document to LinkedIn. LinkedIn does not download from an address:
  the file's bytes are sent to it. So a file is first read (from a public https address, or from the
  agent's own workspace) and then uploaded.
  """

  alias Pepe.Plugins.LinkedIn.Client

  @megabyte 1_048_576
  @limits %{image: 20 * @megabyte, document: 100 * @megabyte, video: 200 * @megabyte}

  @doc "Read a file from a public https address or from the agent's workspace."
  def read(source, kind, ctx) do
    source = source |> to_string() |> String.trim()

    with {:ok, bytes} <- if(String.contains?(source, "://"), do: download(source), else: local(source, ctx)) do
      cond do
        byte_size(bytes) == 0 ->
          {:error, "#{source} is empty."}

        byte_size(bytes) > @limits[kind] ->
          {:error, "#{source} is larger than #{div(@limits[kind], @megabyte)} MB, the most this tool sends as a #{kind}."}

        true ->
          {:ok, bytes}
      end
    end
  end

  # A redirect is not followed: the address that was checked is the one that is read.
  defp download(url) do
    with %URI{scheme: "https", host: host} when is_binary(host) and host != "" <- URI.parse(url),
         :ok <- Pepe.Net.public_host(host) do
      case Req.get(url, decode_body: false, redirect: false, retry: false, receive_timeout: 120_000) do
        {:ok, %{status: 200, body: body}} when is_binary(body) -> {:ok, body}
        {:ok, %{status: status}} when status in 300..399 -> {:error, "#{url} redirects somewhere else. Give the file's final address."}
        {:ok, %{status: status}} -> {:error, "Could not download #{url} (#{status})."}
        {:error, reason} -> {:error, "Could not download #{url}: #{inspect(reason)}"}
      end
    else
      {:error, _} -> {:error, "#{url} is not a public address."}
      _ -> {:error, "#{inspect(url)} is not a public https address."}
    end
  end

  # Only a path inside the workspace: nothing absolute, nothing that climbs out.
  defp local(path, ctx) do
    if Path.type(path) != :relative or ".." in Path.split(path) do
      {:error, "#{inspect(path)} must be a public https address or a file inside the workspace (a relative path)."}
    else
      case File.read(Pepe.Agent.Workspace.resolve_in_ctx(path, ctx)) do
        {:ok, bytes} -> {:ok, bytes}
        {:error, _} -> {:error, "There is no file #{inspect(path)} in the workspace."}
      end
    end
  end

  @doc "Upload a picture and give back its URN."
  def image(settings, owner, bytes), do: simple(settings, "images", "image", owner, bytes)

  @doc "Upload a document (PDF, PPT, PPTX, DOC, DOCX) and give back its URN."
  def document(settings, owner, bytes), do: simple(settings, "documents", "document", owner, bytes)

  defp simple(settings, resource, field, owner, bytes) do
    body = %{"initializeUploadRequest" => %{"owner" => owner}}

    with {:ok, %{body: %{"value" => %{"uploadUrl" => url} = value}}} <-
           Client.call(settings, :post, "/rest/#{resource}?action=initializeUpload", json: body),
         urn when is_binary(urn) <- value[field],
         :ok <- put(url, bytes, auth: {:bearer, settings.token}) do
      {:ok, urn}
    else
      {:error, _} = error -> error
      _ -> {:error, "LinkedIn did not open an upload for the #{field}."}
    end
  end

  @doc "Upload a video in the parts LinkedIn asks for, wait for it to be processed, give back its URN."
  def video(settings, owner, bytes) do
    body = %{
      "initializeUploadRequest" => %{
        "owner" => owner,
        "fileSizeBytes" => byte_size(bytes),
        "uploadCaptions" => false,
        "uploadThumbnail" => false
      }
    }

    with {:ok, %{body: %{"value" => %{"video" => urn, "uploadInstructions" => parts} = value}}} <-
           Client.call(settings, :post, "/rest/videos?action=initializeUpload", json: body),
         {:ok, etags} <- parts(parts, bytes),
         finalize = %{"finalizeUploadRequest" => %{"video" => urn, "uploadToken" => value["uploadToken"] || "", "uploadedPartIds" => etags}},
         {:ok, _} <- Client.call(settings, :post, "/rest/videos?action=finalizeUpload", json: finalize),
         :ok <- wait(settings, urn, Client.max_polls()) do
      {:ok, urn}
    else
      {:error, _} = error -> error
      _ -> {:error, "LinkedIn did not open an upload for the video."}
    end
  end

  defp parts(parts, bytes) do
    Enum.reduce_while(parts, {:ok, []}, fn part, {:ok, acc} ->
      first = part["firstByte"]
      chunk = binary_part(bytes, first, part["lastByte"] - first + 1)

      case Req.put(part["uploadUrl"],
             body: chunk,
             headers: [{"content-type", "application/octet-stream"}],
             retry: false,
             receive_timeout: 300_000
           ) do
        {:ok, %{status: status} = response} when status in 200..299 ->
          {:cont, {:ok, acc ++ [Client.header(response, "etag") || ""]}}

        {:ok, %{status: status}} ->
          {:halt, {:error, "LinkedIn refused a part of the video (#{status}). Nothing was published."}}

        {:error, reason} ->
          {:halt, {:error, "The video upload failed: #{inspect(reason)}. Nothing was published."}}
      end
    end)
  end

  # A video is processed before it can be shown. When LinkedIn will not say how it is going (some
  # sign-ins may write but not read), the post is attempted anyway and LinkedIn has the last word.
  defp wait(settings, urn, tries) do
    case Client.get(settings, "/rest/videos/" <> Client.enc(urn)) do
      {:ok, %{"status" => "AVAILABLE"}} ->
        :ok

      {:ok, %{"status" => "PROCESSING_FAILED"}} ->
        {:error, "LinkedIn could not process the video. Check its format and size. Nothing was published."}

      {:ok, _processing} when tries > 1 ->
        Process.sleep(Client.poll_ms())
        wait(settings, urn, tries - 1)

      _ ->
        :ok
    end
  end

  defp put(url, bytes, extra) do
    case Req.put(url, [body: bytes, retry: false, receive_timeout: 300_000] ++ extra) do
      {:ok, %{status: status}} when status in 200..299 -> :ok
      {:ok, %{status: status}} -> {:error, "LinkedIn refused the upload (#{status}). Nothing was published."}
      {:error, reason} -> {:error, "The upload failed: #{inspect(reason)}. Nothing was published."}
    end
  end
end

defmodule Pepe.Plugins.LinkedIn.Callback do
  @moduledoc """
  Where LinkedIn sends the person back to after they approve the sign-in:
  `/plugin-routes/linkedin/callback`. It only accepts the answer to a sign-in that
  `linkedin_connect` started in the last 15 minutes, once.
  """
  @behaviour Pepe.PluginRoute

  import Plug.Conn
  alias Pepe.Plugins.LinkedIn.Client

  @valid_for 15 * 60

  @impl true
  def route_prefix, do: "linkedin"

  @impl true
  def call(%Plug.Conn{method: "GET"} = conn, ["callback"]) do
    params = fetch_query_params(conn).query_params

    case finish(params) do
      {:ok, name} ->
        body =
          "connected_body"
          |> t("Signed in as %{name}. You can close this tab and go back to the conversation.")
          |> String.replace("%{name}", name)

        page(conn, 200, t("connected_title", "LinkedIn connected"), body)

      {:error, message} ->
        page(conn, 400, t("failed_title", "LinkedIn was not connected"), message)
    end
  end

  def call(conn, _path), do: conn |> put_resp_content_type("text/plain") |> send_resp(404, "not found")

  defp finish(%{"error" => error} = params) do
    {:error,
     "refused"
     |> t("LinkedIn answered: %{reason}. Ask for a new sign-in link and try again.")
     |> String.replace("%{reason}", params["error_description"] || error)}
  end

  defp finish(%{"code" => code, "state" => state}) when is_binary(code) and is_binary(state) do
    with :ok <- expected?(state),
         # One use: the same answer sent twice does nothing the second time.
         :ok <- Client.save(%{"pending_state" => nil, "pending_state_at" => nil}),
         {:ok, app} <- Client.app(),
         {:ok, grant} <-
           Client.grant(
             grant_type: "authorization_code",
             code: code,
             client_id: app.id,
             client_secret: app.secret,
             redirect_uri: Client.redirect_uri()
           ),
         # A new sign-in may be a different person: what was known about the old one goes.
         :ok <- Client.save(Map.merge(%{"refresh_token" => nil, "member_id" => nil, "member_name" => nil}, Client.token_fields(grant))) do
      case Client.whoami(Client.with_token(grant["access_token"])) do
        {:ok, who} ->
          _ = Client.save(%{"member_id" => who.id, "member_name" => who.name})
          {:ok, who.name}

        {:error, _} ->
          {:ok, t("your_account", "your LinkedIn account")}
      end
    end
  end

  defp finish(_params), do: {:error, t("not_a_sign_in", "This address only finishes a sign-in that linkedin_connect started.")}

  defp expected?(state) do
    pending = Client.setting("pending_state")
    age = System.system_time(:second) - (Client.to_int(Client.setting("pending_state_at")) || 0)

    cond do
      not is_binary(pending) ->
        {:error, t("nothing_waiting", "No sign-in is waiting. Ask for a new sign-in link.")}

      age > @valid_for ->
        {:error, t("link_expired", "The sign-in link expired (it lasts 15 minutes). Ask for a new one.")}

      not Plug.Crypto.secure_compare(pending, state) ->
        {:error, t("wrong_sign_in", "This is not the sign-in that was started. Ask for a new sign-in link.")}

      true ->
        :ok
    end
  end

  defp page(conn, status, title, message) do
    html =
      "<!doctype html><html><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">" <>
        "<title>#{escape(title)}</title></head><body style=\"font-family: system-ui, sans-serif; max-width: 32rem; margin: 4rem auto; padding: 0 1rem\">" <>
        "<h1 style=\"font-size: 1.25rem\">#{escape(title)}</h1><p>#{escape(message)}</p></body></html>"

    conn |> put_resp_content_type("text/html") |> send_resp(status, html)
  end

  defp escape(text), do: text |> to_string() |> Plug.HTML.html_escape()

  # This page is read by a person, so it follows Pepe's language (the manifest's "i18n" block).
  # A Pepe that cannot translate a plugin yet shows the English.
  defp t(key, english) do
    if function_exported?(Pepe.Plugins, :text, 3), do: Pepe.Plugins.text("linkedin", key, english), else: english
  end
end

defmodule Pepe.Plugins.LinkedInConnect do
  @behaviour Pepe.Tools.Tool

  import Pepe.Tools.Tool, only: [function: 3]
  alias Pepe.Plugins.LinkedIn.Client

  @impl true
  def name, do: "linkedin_connect"

  @impl true
  def spec do
    function(
      "linkedin_connect",
      "Start signing in to LinkedIn: gives a link for the person to open and approve. The link works once, for 15 minutes. " <>
        "Use it when LinkedIn is not connected yet or the sign-in expired. Whoever opens the link is the account that gets connected.",
      %{"type" => "object", "properties" => %{}}
    )
  end

  @impl true
  def run(_args, _ctx) do
    state = 24 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)

    with {:ok, app} <- Client.app(),
         :ok <- Client.save(%{"pending_state" => state, "pending_state_at" => to_string(System.system_time(:second))}) do
      redirect = Client.redirect_uri()

      query =
        URI.encode_query(
          [response_type: "code", client_id: app.id, redirect_uri: redirect, state: state, scope: Client.scopes()],
          :rfc3986
        )

      {:ok,
       "Open this link, sign in to LinkedIn and approve (it works once, for 15 minutes):\n" <>
         "#{Client.auth_url()}/authorization?#{query}\n\n" <>
         "LinkedIn will send you back to #{redirect}\n" <>
         "If it answers that the address does not match, add exactly that address to the app's Auth tab " <>
         "(Authorized redirect URLs). If it lands on \"not found\", turn the route on with: pepe plugin route enable linkedin"}
    end
  end
end

defmodule Pepe.Plugins.LinkedInStatus do
  @behaviour Pepe.Tools.Tool

  import Pepe.Tools.Tool, only: [function: 3]
  alias Pepe.Plugins.LinkedIn.Client

  @impl true
  def name, do: "linkedin_status"

  @impl true
  def spec do
    function(
      "linkedin_status",
      "Show the LinkedIn connection: who is signed in, how many days the sign-in still lasts, what may be written, " <>
        "the page in use, and the pages this account manages (with their numbers).",
      %{"type" => "object", "properties" => %{}}
    )
  end

  @impl true
  def concurrent?, do: true

  @impl true
  def outside_content?, do: true

  @impl true
  def run(_args, _ctx) do
    with {:ok, settings} <- Client.settings() do
      who =
        case Client.whoami(settings) do
          {:ok, who} -> "Signed in as #{who.name}."
          {:error, message} -> "Signed in, but LinkedIn would not say as whom (#{message})"
        end

      lines = [
        who,
        lasts(),
        "Writing allowed as: #{Client.setting("writes", "LINKEDIN_WRITES") || "no"}.",
        case Client.page() do
          {:ok, urn} -> "Page in use: #{urn}."
          {:error, _} -> "Page in use: none set."
        end,
        pages(settings)
      ]

      {:ok, lines |> Enum.join("\n") |> Client.external()}
    end
  end

  defp lasts do
    case Client.token_seconds_left() do
      nil ->
        "The sign-in's end date is not known (a token pasted by hand). LinkedIn tokens last 60 days."

      left ->
        days = div(max(left, 0), 86_400)
        renew = if Client.setting("refresh_token"), do: " It renews by itself.", else: " After that, sign in again with linkedin_connect."
        "The sign-in lasts #{days} more day(s)." <> renew
    end
  end

  defp pages(settings) do
    case Client.get(settings, "/rest/organizationAcls?q=roleAssignee&state=APPROVED&count=20&start=0") do
      {:ok, %{"elements" => [_ | _] = acls}} ->
        "Pages this account manages:\n" <> Enum.map_join(acls, "\n", &page_line(settings, &1))

      {:ok, _} ->
        "This account manages no page."

      {:error, message} ->
        "Pages: not available with this sign-in (#{message})"
    end
  end

  defp page_line(settings, acl) do
    id = acl["organization"] |> to_string() |> String.split(":") |> List.last()

    name =
      case Client.get(settings, "/rest/organizations/" <> id) do
        {:ok, %{"localizedName" => name}} -> name
        _ -> "(name not available)"
      end

    "  #{id}  #{name}  (#{acl["role"]})"
  end
end

defmodule Pepe.Plugins.LinkedInPage do
  @behaviour Pepe.Tools.Tool

  import Pepe.Tools.Tool, only: [function: 3]
  alias Pepe.Plugins.LinkedIn.Client

  @impl true
  def name, do: "linkedin_page"

  @impl true
  def spec do
    function(
      "linkedin_page",
      "Show the LinkedIn page: name, address, followers, and its numbers (post impressions, clicks, reactions, comments, " <>
        "shares, page views). Without `days` the numbers are for the page's whole life; with it, for the last days, " <>
        "plus the followers gained.",
      %{
        "type" => "object",
        "properties" => %{
          "days" => %{"type" => "integer", "description" => "Only the last N days (1 to 365). Leave out for the whole life of the page."}
        }
      }
    )
  end

  @impl true
  def concurrent?, do: true

  @impl true
  def outside_content?, do: true

  @impl true
  def run(args, _ctx) do
    days = if is_integer(args["days"]), do: args["days"] |> min(365) |> max(1)

    with {:ok, settings} <- Client.settings(),
         {:ok, urn} <- Client.page(),
         id = urn |> String.split(":") |> List.last(),
         {:ok, org} <- Client.get(settings, "/rest/organizations/" <> id) do
      entity = Client.enc(urn)
      now = System.system_time(:millisecond)
      range = if days, do: "&timeIntervals=(timeRange:(start:#{now - days * 86_400_000},end:#{now}),timeGranularityType:DAY)", else: ""
      # Follower numbers are only ready up to two days ago.
      follower_range =
        if days,
          do: "&timeIntervals=(timeRange:(start:#{now - (days + 2) * 86_400_000},end:#{now - 2 * 86_400_000}),timeGranularityType:DAY)"

      lines =
        [
          "#{org["localizedName"]}#{if org["vanityName"], do: " (linkedin.com/company/#{org["vanityName"]})"}",
          if(org["localizedWebsite"], do: "Site: #{org["localizedWebsite"]}"),
          followers(settings, urn),
          if(days, do: "Numbers for the last #{days} day(s):", else: "Numbers for the page's whole life:"),
          shares(settings, entity, range),
          views(settings, entity, range),
          if(follower_range, do: gained(settings, entity, follower_range))
        ]
        |> Enum.reject(&is_nil/1)

      {:ok, lines |> Enum.join("\n") |> Client.external()}
    end
  end

  defp followers(settings, urn) do
    case Client.get(settings, "/rest/networkSizes/#{Client.enc(urn)}?edgeType=COMPANY_FOLLOWED_BY_MEMBER") do
      {:ok, %{"firstDegreeSize" => n}} -> "Followers: #{n}"
      _ -> "Followers: not available."
    end
  end

  defp shares(settings, entity, range) do
    case Client.get(settings, "/rest/organizationalEntityShareStatistics?q=organizationalEntity&organizationalEntity=#{entity}#{range}") do
      {:ok, %{"elements" => [_ | _] = elements}} ->
        total = fn key -> elements |> Enum.map(&(get_in(&1, ["totalShareStatistics", key]) || 0)) |> Enum.sum() end

        "  Posts: #{total.("impressionCount")} impressions, #{total.("clickCount")} clicks, #{total.("likeCount")} reactions, " <>
          "#{total.("commentCount")} comments, #{total.("shareCount")} shares."

      {:ok, _} ->
        "  Posts: no numbers yet."

      {:error, message} ->
        "  Posts: not available (#{message})"
    end
  end

  defp views(settings, entity, range) do
    case Client.get(settings, "/rest/organizationPageStatistics?q=organization&organization=#{entity}#{range}") do
      {:ok, %{"elements" => [_ | _] = elements}} ->
        views = elements |> Enum.map(&(get_in(&1, ["totalPageStatistics", "views", "allPageViews", "pageViews"]) || 0)) |> Enum.sum()
        "  Page views: #{views}"

      {:ok, _} ->
        "  Page views: no numbers yet."

      {:error, message} ->
        "  Page views: not available (#{message})"
    end
  end

  defp gained(settings, entity, range) do
    case Client.get(settings, "/rest/organizationalEntityFollowerStatistics?q=organizationalEntity&organizationalEntity=#{entity}#{range}") do
      {:ok, %{"elements" => elements}} when is_list(elements) ->
        gain = fn key -> elements |> Enum.map(&(get_in(&1, ["followerGains", key]) || 0)) |> Enum.sum() end
        "  Followers gained (up to two days ago): #{gain.("organicFollowerGain")} organic, #{gain.("paidFollowerGain")} paid."

      _ ->
        "  Followers gained: not available."
    end
  end
end

defmodule Pepe.Plugins.LinkedInPosts do
  @behaviour Pepe.Tools.Tool

  import Pepe.Tools.Tool, only: [function: 3]
  alias Pepe.Plugins.LinkedIn.Client

  @impl true
  def name, do: "linkedin_posts"

  @impl true
  def spec do
    function(
      "linkedin_posts",
      "List the LinkedIn page's posts, newest first, with the date, the start of the text, the post id and the link. " <>
        "Only the page's posts: LinkedIn does not let an app read a personal profile's posts.",
      %{
        "type" => "object",
        "properties" => %{
          "max" => %{"type" => "integer", "description" => "How many posts (1 to 50, default 10)."},
          "skip" => %{"type" => "integer", "description" => "How many to skip, to see older ones (default 0)."}
        }
      }
    )
  end

  @impl true
  def concurrent?, do: true

  @impl true
  def outside_content?, do: true

  @impl true
  def run(args, _ctx) do
    max = if is_integer(args["max"]), do: args["max"] |> min(50) |> max(1), else: 10
    skip = if is_integer(args["skip"]) and args["skip"] > 0, do: args["skip"], else: 0

    with {:ok, settings} <- Client.settings(),
         {:ok, urn} <- Client.page(),
         {:ok, body} <- Client.get(settings, "/rest/posts?author=#{Client.enc(urn)}&q=author&count=#{max}&start=#{skip}&sortBy=CREATED") do
      case body["elements"] do
        [_ | _] = posts -> {:ok, posts |> Enum.map_join("\n", &line/1) |> Client.external()}
        _ -> {:ok, "The page has no posts#{if skip > 0, do: " after the first #{skip}"}."}
      end
    end
  end

  defp line(post) do
    state = if post["lifecycleState"] in [nil, "PUBLISHED"], do: "", else: " [#{post["lifecycleState"]}]"

    "#{Client.date(post["publishedAt"] || post["createdAt"])}#{state} #{kind(post)}: #{Client.clip(Client.plain(post["commentary"]), 110)}\n" <>
      "  #{post["id"]}  #{Client.link(post["id"])}"
  end

  @doc false
  def kind(%{"reshareContext" => %{"parent" => _}}), do: "reshare"
  def kind(%{"content" => %{"multiImage" => _}}), do: "pictures"
  def kind(%{"content" => %{"article" => _}}), do: "link"
  def kind(%{"content" => %{"media" => %{"id" => "urn:li:video:" <> _}}}), do: "video"
  def kind(%{"content" => %{"media" => %{"id" => "urn:li:document:" <> _}}}), do: "document"
  def kind(%{"content" => %{"media" => _}}), do: "picture"
  def kind(%{"content" => %{"poll" => _}}), do: "poll"
  def kind(_post), do: "text"
end

defmodule Pepe.Plugins.LinkedInPost do
  @behaviour Pepe.Tools.Tool

  import Pepe.Tools.Tool, only: [function: 3]
  alias Pepe.Plugins.LinkedIn.Client

  @impl true
  def name, do: "linkedin_post"

  @impl true
  def spec do
    function(
      "linkedin_post",
      "Read one LinkedIn post in full: its text, what it carries, its reactions and number of comments, and, for a " <>
        "page's post, its impressions and clicks.",
      %{
        "type" => "object",
        "properties" => %{"post" => %{"type" => "string", "description" => "The post id (like urn:li:share:123) or the post's address."}},
        "required" => ["post"]
      }
    )
  end

  @impl true
  def concurrent?, do: true

  @impl true
  def outside_content?, do: true

  @impl true
  def run(%{"post" => post}, _ctx) do
    with {:ok, urn} <- Client.post_urn(post),
         {:ok, settings} <- Client.settings(),
         {:ok, body} <- Client.get(settings, "/rest/posts/" <> Client.enc(urn)) do
      lines =
        [
          "#{Client.date(body["publishedAt"] || body["createdAt"])} #{Pepe.Plugins.LinkedInPosts.kind(body)} by #{body["author"]} " <>
            "(#{body["visibility"]}, #{body["lifecycleState"]})",
          Client.link(urn),
          "",
          Client.plain(body["commentary"]),
          "",
          attached(body),
          social(settings, urn),
          reach(settings, urn, body["author"])
        ]
        |> Enum.reject(&is_nil/1)

      {:ok, lines |> Enum.join("\n") |> Client.external()}
    end
  end

  def run(_args, _ctx), do: {:error, "linkedin_post needs a `post`."}

  defp attached(%{"content" => %{"article" => article}}), do: "Link: #{article["source"]} (#{article["title"]})"
  defp attached(%{"content" => %{"multiImage" => %{"images" => images}}}), do: "Pictures: #{length(images)}"
  defp attached(%{"content" => %{"media" => media}}), do: "Attached: #{media["id"]}#{if media["title"], do: " (#{media["title"]})"}"
  defp attached(%{"reshareContext" => %{"parent" => parent}}), do: "Reshare of: #{parent}"
  defp attached(_post), do: nil

  defp social(settings, urn) do
    case Client.get(settings, "/rest/socialMetadata/" <> Client.enc(urn)) do
      {:ok, meta} ->
        reactions =
          case meta["reactionSummaries"] do
            summaries when is_map(summaries) and map_size(summaries) > 0 ->
              Enum.map_join(summaries, ", ", fn {type, summary} -> "#{summary["count"]} #{type}" end)

            _ ->
              "none"
          end

        "Reactions: #{reactions}. Comments: #{get_in(meta, ["commentSummary", "count"]) || 0} (#{meta["commentsState"] || "OPEN"})."

      {:error, message} ->
        "Reactions and comments: not available (#{message})"
    end
  end

  defp reach(settings, urn, "urn:li:organization:" <> _ = author) do
    list = if String.starts_with?(urn, "urn:li:ugcPost:"), do: "ugcPosts", else: "shares"

    path =
      "/rest/organizationalEntityShareStatistics?q=organizationalEntity&organizationalEntity=#{Client.enc(author)}&#{list}=List(#{Client.enc(urn)})"

    case Client.get(settings, path) do
      {:ok, %{"elements" => [%{"totalShareStatistics" => stats} | _]}} ->
        "Reach: #{stats["impressionCount"] || 0} impressions, #{stats["clickCount"] || 0} clicks, #{stats["shareCount"] || 0} shares."

      _ ->
        nil
    end
  end

  defp reach(_settings, _urn, _author), do: nil
end

defmodule Pepe.Plugins.LinkedInComments do
  @behaviour Pepe.Tools.Tool

  import Pepe.Tools.Tool, only: [function: 3]
  alias Pepe.Plugins.LinkedIn.Client

  @impl true
  def name, do: "linkedin_comments"

  @impl true
  def spec do
    function(
      "linkedin_comments",
      "List the comments on a LinkedIn post, or the replies to one comment: who wrote each (LinkedIn gives an id, not a " <>
        "name), when, the text, its likes and its comment id (needed to reply, edit, delete or react).",
      %{
        "type" => "object",
        "properties" => %{
          "on" => %{"type" => "string", "description" => "A post id or address (for its comments), or a comment id (for its replies)."},
          "max" => %{"type" => "integer", "description" => "How many (1 to 50, default 20)."},
          "skip" => %{"type" => "integer", "description" => "How many to skip (default 0)."}
        },
        "required" => ["on"]
      }
    )
  end

  @impl true
  def concurrent?, do: true

  @impl true
  def outside_content?, do: true

  @impl true
  def run(%{"on" => on} = args, _ctx) do
    max = if is_integer(args["max"]), do: args["max"] |> min(50) |> max(1), else: 20
    skip = if is_integer(args["skip"]) and args["skip"] > 0, do: args["skip"], else: 0

    with {:ok, urn} <- Client.target_urn(on),
         {:ok, settings} <- Client.settings(),
         {:ok, body} <- Client.get(settings, "/rest/socialActions/#{Client.enc(urn)}/comments?count=#{max}&start=#{skip}") do
      case body["elements"] do
        [_ | _] = comments -> {:ok, comments |> Enum.map_join("\n", &line/1) |> Client.external()}
        _ -> {:ok, "No comments."}
      end
    end
  end

  def run(_args, _ctx), do: {:error, "linkedin_comments needs `on`: a post or a comment."}

  defp line(comment) do
    likes = get_in(comment, ["likesSummary", "totalLikes"]) || 0
    replies = get_in(comment, ["commentsSummary", "aggregatedTotalComments"]) || 0

    "#{Client.date(get_in(comment, ["created", "time"]))} #{comment["actor"]}: #{Client.clip(get_in(comment, ["message", "text"]) || "", 400)}\n" <>
      "  #{comment["commentUrn"] || comment["id"]}  (#{likes} likes, #{replies} replies)"
  end
end

defmodule Pepe.Plugins.LinkedInActivity do
  @behaviour Pepe.Tools.Tool

  import Pepe.Tools.Tool, only: [function: 3]
  alias Pepe.Plugins.LinkedIn.Client

  @kinds %{
    "comments" => "COMMENT",
    "mentions" => "SHARE_MENTION",
    "shares" => "SHARE",
    "reactions" => "LIKE",
    "comment_edits" => "COMMENT_EDIT",
    "comment_deletes" => "COMMENT_DELETE"
  }

  @impl true
  def name, do: "linkedin_activity"

  @impl true
  def spec do
    function(
      "linkedin_activity",
      "What happened around the LinkedIn page lately: new comments on its posts, posts that mention it, shares of its " <>
        "posts, reactions. Each line gives the post it happened on and the new comment or post, to read or answer next. " <>
        "LinkedIn keeps this for 60 days.",
      %{
        "type" => "object",
        "properties" => %{
          "kinds" => %{
            "type" => "array",
            "items" => %{"type" => "string", "enum" => Map.keys(@kinds)},
            "description" => "What to look for (default: comments, mentions and shares)."
          },
          "days" => %{"type" => "integer", "description" => "Only the last N days (1 to 60, default 7)."},
          "max" => %{"type" => "integer", "description" => "How many (1 to 50, default 20)."}
        }
      }
    )
  end

  @impl true
  def concurrent?, do: true

  @impl true
  def outside_content?, do: true

  @impl true
  def run(args, _ctx) do
    max = if is_integer(args["max"]), do: args["max"] |> min(50) |> max(1), else: 20
    days = if is_integer(args["days"]), do: args["days"] |> min(60) |> max(1), else: 7
    now = System.system_time(:millisecond)

    with {:ok, actions} <- actions(args["kinds"]),
         {:ok, settings} <- Client.settings(),
         {:ok, urn} <- Client.page(),
         path =
           "/rest/organizationalEntityNotifications?q=criteria&actions=List(#{Enum.join(actions, ",")})" <>
             "&organizationalEntity=#{Client.enc(urn)}&timeRange=(start:#{now - days * 86_400_000},end:#{now})&count=#{max}",
         {:ok, body} <- Client.get(settings, path) do
      case body["elements"] do
        [_ | _] = events -> {:ok, events |> Enum.map_join("\n", &line/1) |> Client.external()}
        _ -> {:ok, "Nothing new in the last #{days} day(s)."}
      end
    end
  end

  defp actions(nil), do: {:ok, ["COMMENT", "SHARE_MENTION", "SHARE"]}

  defp actions(kinds) when is_list(kinds) and kinds != [] do
    case Enum.reject(kinds, &Map.has_key?(@kinds, &1)) do
      [] -> {:ok, kinds |> Enum.uniq() |> Enum.map(&@kinds[&1])}
      unknown -> {:error, "Unknown kinds: #{Enum.join(unknown, ", ")}. Use: #{@kinds |> Map.keys() |> Enum.join(", ")}."}
    end
  end

  defp actions(_other), do: {:error, "`kinds` must be a list."}

  defp line(event) do
    "#{Client.date(event["lastModifiedAt"])} #{event["action"]} on #{event["sourcePost"] || "?"}" <>
      if(event["generatedActivity"], do: "\n  new: #{event["generatedActivity"]}", else: "")
  end
end

defmodule Pepe.Plugins.LinkedInPublish do
  @behaviour Pepe.Tools.Tool

  import Pepe.Tools.Tool, only: [function: 3]
  alias Pepe.Plugins.LinkedIn.Client
  alias Pepe.Plugins.LinkedIn.Media

  @max_text 3000

  @impl true
  def name, do: "linkedin_publish"

  @impl true
  def spec do
    function(
      "linkedin_publish",
      "Publish a post on LinkedIn, right now and for everyone to see, as the company page or as the signed-in person. " <>
        "Text alone, or text with ONE of: a link, pictures (1 to 20), a video, a document, or a reshare of another post. " <>
        "A file is a public https address or a file in the workspace. Hashtags are written as #word; mention a page or a " <>
        "person as @[Exact Name](urn:li:organization:123). Gives back the post's link and id.",
      %{
        "type" => "object",
        "properties" => %{
          "as" => %{
            "type" => "string",
            "enum" => ["page", "me"],
            "description" => "Publish as the company page or as the signed-in person."
          },
          "text" => %{"type" => "string", "description" => "The post's text (up to 3000 characters)."},
          "link_url" => %{"type" => "string", "description" => "A link to attach. LinkedIn does not read the page, so give the title too."},
          "link_title" => %{"type" => "string", "description" => "The link's title (needed with link_url)."},
          "link_description" => %{"type" => "string", "description" => "A short description of the link."},
          "link_image" => %{"type" => "string", "description" => "A picture for the link's preview (address or workspace file)."},
          "images" => %{
            "type" => "array",
            "items" => %{"type" => "string"},
            "description" => "1 to 20 pictures (JPG, PNG or GIF), in order."
          },
          "image_alts" => %{
            "type" => "array",
            "items" => %{"type" => "string"},
            "description" => "A description of each picture, in the same order, for people who cannot see it."
          },
          "video" => %{"type" => "string", "description" => "A video (MP4), up to 200 MB."},
          "document" => %{"type" => "string", "description" => "A document (PDF, PPT, PPTX, DOC, DOCX), shown as a carousel of pages."},
          "title" => %{"type" => "string", "description" => "A title for the video or the document."},
          "reshare_of" => %{
            "type" => "string",
            "description" => "The id or address of a post to reshare, with `text` as the comment on it."
          },
          "visibility" => %{
            "type" => "string",
            "enum" => ["public", "connections"],
            "description" => "Who sees it (default public). \"connections\" only works as \"me\"."
          }
        },
        "required" => ["as"]
      }
    )
  end

  @impl true
  def run(%{"as" => as} = args, ctx) do
    with :ok <- Client.writable?(as),
         {:ok, kind} <- kind(args),
         {:ok, text} <- text(args["text"], kind),
         {:ok, visibility} <- visibility(args["visibility"], as),
         {:ok, settings} <- Client.settings(),
         {:ok, actor} <- Client.actor(settings, as),
         {:ok, extra} <- content(kind, args, settings, actor, ctx) do
      body =
        Map.merge(
          %{
            "author" => actor,
            "commentary" => Client.commentary(text),
            "visibility" => visibility,
            "distribution" => %{"feedDistribution" => "MAIN_FEED", "targetEntities" => [], "thirdPartyDistributionChannels" => []},
            "lifecycleState" => "PUBLISHED",
            "isReshareDisabledByAuthor" => false
          },
          extra
        )

      with {:ok, response} <- Client.call(settings, :post, "/rest/posts", json: body) do
        case Client.header(response, "x-restli-id") do
          nil -> {:ok, "Published as #{as}."}
          urn -> {:ok, "Published as #{as}: #{Client.link(urn)} (post id #{urn})"}
        end
      end
    end
  end

  def run(_args, _ctx), do: {:error, "linkedin_publish needs `as`: \"page\" or \"me\"."}

  defp kind(args) do
    given =
      for {key, kind} <- [{"link_url", :link}, {"images", :images}, {"video", :video}, {"document", :document}, {"reshare_of", :reshare}],
          args[key] not in [nil, "", []],
          do: kind

    case given do
      [] ->
        {:ok, :text}

      [one] ->
        {:ok, one}

      _ ->
        {:error, "A post carries one thing: a link, pictures, a video, a document or a reshare. Not #{Enum.join(given, " and ")} together."}
    end
  end

  defp text(nil, kind) when kind != :text, do: {:ok, ""}
  defp text("", kind) when kind != :text, do: {:ok, ""}
  defp text(value, _kind), do: Client.text(value, @max_text, "post's text")

  defp visibility(value, _as) when value in [nil, "public"], do: {:ok, "PUBLIC"}
  defp visibility("connections", "me"), do: {:ok, "CONNECTIONS"}
  defp visibility("connections", _as), do: {:error, "Only a personal post can be limited to connections; a page's post is public."}
  defp visibility(other, _as), do: {:error, "`visibility` must be \"public\" or \"connections\", not #{inspect(other)}."}

  defp content(:text, _args, _settings, _actor, _ctx), do: {:ok, %{}}

  defp content(:reshare, args, _settings, _actor, _ctx) do
    with {:ok, parent} <- Client.post_urn(args["reshare_of"]), do: {:ok, %{"reshareContext" => %{"parent" => parent}}}
  end

  defp content(:link, args, settings, actor, ctx) do
    url = args["link_url"] |> to_string() |> String.trim()

    cond do
      not Regex.match?(~r{\Ahttps?://[^\s]+\z}, url) ->
        {:error, "#{inspect(url)} is not a web address."}

      args["link_title"] in [nil, ""] ->
        {:error, "A link needs a `link_title`: LinkedIn does not read the page to find one."}

      true ->
        with {:ok, thumbnail} <- thumbnail(args["link_image"], settings, actor, ctx) do
          article =
            %{"source" => url, "title" => args["link_title"], "description" => args["link_description"], "thumbnail" => thumbnail}
            |> Map.reject(fn {_key, value} -> value in [nil, ""] end)

          {:ok, %{"content" => %{"article" => article}}}
        end
    end
  end

  defp content(:images, %{"images" => sources} = args, settings, actor, ctx) when is_list(sources) and length(sources) in 1..20 do
    alts = if is_list(args["image_alts"]), do: args["image_alts"], else: []

    with {:ok, urns} <- upload_all(sources, settings, actor, ctx) do
      case Enum.with_index(urns) do
        [{urn, 0}] ->
          {:ok, %{"content" => %{"media" => with_alt(%{"id" => urn}, Enum.at(alts, 0))}}}

        indexed ->
          {:ok,
           %{
             "content" => %{"multiImage" => %{"images" => Enum.map(indexed, fn {urn, i} -> with_alt(%{"id" => urn}, Enum.at(alts, i)) end)}}
           }}
      end
    end
  end

  defp content(:images, _args, _settings, _actor, _ctx), do: {:error, "`images` takes a list of 1 to 20 pictures."}

  defp content(:video, args, settings, actor, ctx) do
    with {:ok, bytes} <- Media.read(args["video"], :video, ctx),
         {:ok, urn} <- Media.video(settings, actor, bytes) do
      {:ok, %{"content" => %{"media" => titled(%{"id" => urn}, args["title"])}}}
    end
  end

  defp content(:document, args, settings, actor, ctx) do
    with {:ok, bytes} <- Media.read(args["document"], :document, ctx),
         {:ok, urn} <- Media.document(settings, actor, bytes) do
      {:ok, %{"content" => %{"media" => titled(%{"id" => urn}, args["title"] || Path.basename(to_string(args["document"])))}}}
    end
  end

  defp thumbnail(source, _settings, _actor, _ctx) when source in [nil, ""], do: {:ok, nil}

  defp thumbnail(source, settings, actor, ctx) do
    with {:ok, bytes} <- Media.read(source, :image, ctx), do: Media.image(settings, actor, bytes)
  end

  # Every picture is read before any is sent, so a bad address stops it with nothing uploaded.
  defp upload_all(sources, settings, actor, ctx) do
    read =
      Enum.reduce_while(sources, {:ok, []}, fn source, {:ok, acc} ->
        case Media.read(source, :image, ctx) do
          {:ok, bytes} -> {:cont, {:ok, acc ++ [bytes]}}
          error -> {:halt, error}
        end
      end)

    with {:ok, files} <- read do
      Enum.reduce_while(files, {:ok, []}, fn bytes, {:ok, acc} ->
        case Media.image(settings, actor, bytes) do
          {:ok, urn} -> {:cont, {:ok, acc ++ [urn]}}
          error -> {:halt, error}
        end
      end)
    end
  end

  defp with_alt(media, alt) when is_binary(alt) and alt != "", do: Map.put(media, "altText", alt)
  defp with_alt(media, _alt), do: media

  defp titled(media, title) when is_binary(title) and title != "", do: Map.put(media, "title", title)
  defp titled(media, _title), do: media
end

defmodule Pepe.Plugins.LinkedInEditPost do
  @behaviour Pepe.Tools.Tool

  import Pepe.Tools.Tool, only: [function: 3]
  alias Pepe.Plugins.LinkedIn.Client

  @impl true
  def name, do: "linkedin_edit_post"

  @impl true
  def spec do
    function(
      "linkedin_edit_post",
      "Change the text of a LinkedIn post that is already published. Only the text can change; pictures, video and link stay.",
      %{
        "type" => "object",
        "properties" => %{
          "as" => %{
            "type" => "string",
            "enum" => ["page", "me"],
            "description" => "Whose post it is: the company page's or the signed-in person's."
          },
          "post" => %{"type" => "string", "description" => "The post id or address."},
          "text" => %{"type" => "string", "description" => "The new text (up to 3000 characters)."}
        },
        "required" => ["as", "post", "text"]
      }
    )
  end

  @impl true
  def run(%{"as" => as, "post" => post, "text" => text}, _ctx) do
    with :ok <- Client.writable?(as),
         {:ok, urn} <- Client.post_urn(post),
         {:ok, text} <- Client.text(text, 3000, "post's text"),
         {:ok, settings} <- Client.settings(),
         {:ok, _} <-
           Client.call(settings, :post, "/rest/posts/" <> Client.enc(urn),
             headers: [{"x-restli-method", "PARTIAL_UPDATE"}],
             json: %{"patch" => %{"$set" => %{"commentary" => Client.commentary(text)}}}
           ) do
      {:ok, "The post's text was changed: #{Client.link(urn)}"}
    end
  end

  def run(_args, _ctx), do: {:error, "linkedin_edit_post needs `as`, a `post` and the new `text`."}
end

defmodule Pepe.Plugins.LinkedInDeletePost do
  @behaviour Pepe.Tools.Tool

  import Pepe.Tools.Tool, only: [function: 3]
  alias Pepe.Plugins.LinkedIn.Client

  @impl true
  def name, do: "linkedin_delete_post"

  @impl true
  def spec do
    function(
      "linkedin_delete_post",
      "Delete a LinkedIn post for good, with its comments and reactions. It cannot be brought back.",
      %{
        "type" => "object",
        "properties" => %{
          "as" => %{
            "type" => "string",
            "enum" => ["page", "me"],
            "description" => "Whose post it is: the company page's or the signed-in person's."
          },
          "post" => %{"type" => "string", "description" => "The post id or address."}
        },
        "required" => ["as", "post"]
      }
    )
  end

  @impl true
  def run(%{"as" => as, "post" => post}, _ctx) do
    with :ok <- Client.writable?(as),
         {:ok, urn} <- Client.post_urn(post),
         {:ok, settings} <- Client.settings(),
         {:ok, _} <- Client.call(settings, :delete, "/rest/posts/" <> Client.enc(urn)) do
      {:ok, "Deleted the post #{urn}."}
    end
  end

  def run(_args, _ctx), do: {:error, "linkedin_delete_post needs `as` and a `post`."}
end

defmodule Pepe.Plugins.LinkedInComment do
  @behaviour Pepe.Tools.Tool

  import Pepe.Tools.Tool, only: [function: 3]
  alias Pepe.Plugins.LinkedIn.Client

  @max_text 1250

  @impl true
  def name, do: "linkedin_comment"

  @impl true
  def spec do
    function(
      "linkedin_comment",
      "Write a comment on a LinkedIn post, or a reply to a comment, as the company page or as the signed-in person. " <>
        "Everyone who sees the post sees it. Gives back the new comment's id.",
      %{
        "type" => "object",
        "properties" => %{
          "as" => %{
            "type" => "string",
            "enum" => ["page", "me"],
            "description" => "Comment as the company page or as the signed-in person."
          },
          "on" => %{"type" => "string", "description" => "A post id or address (to comment on it), or a comment id (to reply to it)."},
          "text" => %{"type" => "string", "description" => "The comment (up to 1250 characters)."}
        },
        "required" => ["as", "on", "text"]
      }
    )
  end

  @impl true
  def run(%{"as" => as, "on" => on, "text" => text}, _ctx) do
    with :ok <- Client.writable?(as),
         {:ok, target} <- target(on),
         {:ok, text} <- Client.text(text, @max_text, "comment"),
         {:ok, settings} <- Client.settings(),
         {:ok, actor} <- Client.actor(settings, as),
         body = Map.merge(%{"actor" => actor, "object" => target.object, "message" => %{"text" => text}}, target.extra),
         {:ok, response} <- Client.call(settings, :post, "/rest/socialActions/#{Client.enc(target.path)}/comments", json: body) do
      id = (is_map(response.body) && (response.body["commentUrn"] || response.body["id"])) || Client.header(response, "x-restli-id")
      {:ok, "Commented as #{as}#{if id, do: " (comment id #{id})"}."}
    end
  end

  def run(_args, _ctx), do: {:error, "linkedin_comment needs `as`, `on` (a post or a comment) and the `text`."}

  # A reply goes to the comment's own address and names the post it all hangs from.
  defp target(on) do
    case Client.comment_urn(on) do
      {:ok, comment} ->
        {:ok, %{path: comment.urn, object: comment.thread, extra: %{"parentComment" => comment.urn}}}

      _ ->
        with {:ok, urn} <- Client.post_urn(on), do: {:ok, %{path: urn, object: urn, extra: %{}}}
    end
  end
end

defmodule Pepe.Plugins.LinkedInEditComment do
  @behaviour Pepe.Tools.Tool

  import Pepe.Tools.Tool, only: [function: 3]
  alias Pepe.Plugins.LinkedIn.Client

  @impl true
  def name, do: "linkedin_edit_comment"

  @impl true
  def spec do
    function(
      "linkedin_edit_comment",
      "Change the text of a comment that the company page or the signed-in person wrote on LinkedIn.",
      %{
        "type" => "object",
        "properties" => %{
          "as" => %{
            "type" => "string",
            "enum" => ["page", "me"],
            "description" => "Who wrote the comment: the company page or the signed-in person."
          },
          "comment" => %{"type" => "string", "description" => "The comment id (like urn:li:comment:(urn:li:activity:1,2))."},
          "text" => %{"type" => "string", "description" => "The new text (up to 1250 characters)."}
        },
        "required" => ["as", "comment", "text"]
      }
    )
  end

  @impl true
  def run(%{"as" => as, "comment" => comment, "text" => text}, _ctx) do
    with :ok <- Client.writable?(as),
         {:ok, comment} <- Client.comment_urn(comment),
         {:ok, text} <- Client.text(text, 1250, "comment"),
         {:ok, settings} <- Client.settings(),
         {:ok, actor} <- Client.actor(settings, as),
         path = "/rest/socialActions/#{Client.enc(comment.thread)}/comments/#{comment.id}?actor=#{Client.enc(actor)}",
         {:ok, _} <-
           Client.call(settings, :post, path,
             headers: [{"x-restli-method", "PARTIAL_UPDATE"}],
             json: %{"patch" => %{"message" => %{"$set" => %{"text" => text}}}}
           ) do
      {:ok, "The comment's text was changed."}
    end
  end

  def run(_args, _ctx), do: {:error, "linkedin_edit_comment needs `as`, a `comment` and the new `text`."}
end

defmodule Pepe.Plugins.LinkedInDeleteComment do
  @behaviour Pepe.Tools.Tool

  import Pepe.Tools.Tool, only: [function: 3]
  alias Pepe.Plugins.LinkedIn.Client

  @impl true
  def name, do: "linkedin_delete_comment"

  @impl true
  def spec do
    function(
      "linkedin_delete_comment",
      "Delete a comment on LinkedIn for good: one the company page or the signed-in person wrote, or, as the page, " <>
        "somebody else's comment on the page's own post. It cannot be brought back.",
      %{
        "type" => "object",
        "properties" => %{
          "as" => %{
            "type" => "string",
            "enum" => ["page", "me"],
            "description" => "Delete it as the company page or as the signed-in person."
          },
          "comment" => %{"type" => "string", "description" => "The comment id (like urn:li:comment:(urn:li:activity:1,2))."}
        },
        "required" => ["as", "comment"]
      }
    )
  end

  @impl true
  def run(%{"as" => as, "comment" => comment}, _ctx) do
    with :ok <- Client.writable?(as),
         {:ok, comment} <- Client.comment_urn(comment),
         {:ok, settings} <- Client.settings(),
         {:ok, actor} <- Client.actor(settings, as),
         path = "/rest/socialActions/#{Client.enc(comment.thread)}/comments/#{comment.id}?actor=#{Client.enc(actor)}",
         {:ok, _} <- Client.call(settings, :delete, path) do
      {:ok, "Deleted the comment #{comment.urn}."}
    end
  end

  def run(_args, _ctx), do: {:error, "linkedin_delete_comment needs `as` and a `comment`."}
end

defmodule Pepe.Plugins.LinkedInReact do
  @behaviour Pepe.Tools.Tool

  import Pepe.Tools.Tool, only: [function: 3]
  alias Pepe.Plugins.LinkedIn.Client

  @types %{
    "like" => "LIKE",
    "celebrate" => "PRAISE",
    "love" => "EMPATHY",
    "insightful" => "INTEREST",
    "support" => "APPRECIATION",
    "funny" => "ENTERTAINMENT"
  }

  @impl true
  def name, do: "linkedin_react"

  @impl true
  def spec do
    function(
      "linkedin_react",
      "React to a LinkedIn post or comment (like, celebrate, love, insightful, support, funny), or take the reaction " <>
        "back, as the company page or as the signed-in person.",
      %{
        "type" => "object",
        "properties" => %{
          "as" => %{"type" => "string", "enum" => ["page", "me"], "description" => "React as the company page or as the signed-in person."},
          "on" => %{"type" => "string", "description" => "A post id or address, or a comment id."},
          "reaction" => %{"type" => "string", "enum" => Map.keys(@types), "description" => "Which reaction (default like)."},
          "remove" => %{"type" => "boolean", "description" => "True to take the reaction back instead."}
        },
        "required" => ["as", "on"]
      }
    )
  end

  @impl true
  def run(%{"as" => as, "on" => on} = args, _ctx) do
    with :ok <- Client.writable?(as),
         {:ok, urn} <- Client.target_urn(on),
         {:ok, type} <- type(args["reaction"]),
         {:ok, settings} <- Client.settings(),
         {:ok, actor} <- Client.actor(settings, as) do
      if args["remove"] == true do
        with {:ok, _} <- Client.call(settings, :delete, "/rest/reactions/(actor:#{Client.enc(actor)},entity:#{Client.enc(urn)})") do
          {:ok, "Took back the reaction on #{urn}."}
        end
      else
        with {:ok, _} <-
               Client.call(settings, :post, "/rest/reactions?actor=#{Client.enc(actor)}", json: %{"root" => urn, "reactionType" => type}) do
          {:ok, "Reacted (#{args["reaction"] || "like"}) as #{as} on #{urn}."}
        end
      end
    end
  end

  def run(_args, _ctx), do: {:error, "linkedin_react needs `as` and `on` (a post or a comment)."}

  defp type(nil), do: {:ok, "LIKE"}

  defp type(value) do
    case @types[to_string(value) |> String.downcase()] do
      nil -> {:error, "Unknown reaction #{inspect(value)}. Use: #{@types |> Map.keys() |> Enum.join(", ")}."}
      type -> {:ok, type}
    end
  end
end
