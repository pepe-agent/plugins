defmodule Pepe.Plugins.LinkedInTest do
  @moduledoc """
  The LinkedIn plugin against a fake of LinkedIn: the sign-in (link, callback, token), what each
  tool sends (addresses, headers, bodies), how it reads the answers, and what it refuses to do.
  Nothing here talks to the real service.
  """
  use ExUnit.Case, async: false

  import Plug.Test, only: [conn: 2]

  alias Pepe.Plugins.LinkedIn.Callback
  alias Pepe.Plugins.LinkedIn.Client
  alias Pepe.Plugins.LinkedInActivity
  alias Pepe.Plugins.LinkedInComment
  alias Pepe.Plugins.LinkedInComments
  alias Pepe.Plugins.LinkedInConnect
  alias Pepe.Plugins.LinkedInDeleteComment
  alias Pepe.Plugins.LinkedInDeletePost
  alias Pepe.Plugins.LinkedInEditComment
  alias Pepe.Plugins.LinkedInEditPost
  alias Pepe.Plugins.LinkedInPage
  alias Pepe.Plugins.LinkedInPost
  alias Pepe.Plugins.LinkedInPosts
  alias Pepe.Plugins.LinkedInPublish
  alias Pepe.Plugins.LinkedInReact
  alias Pepe.Plugins.LinkedInStatus

  @page "urn:li:organization:2414183"
  @page_enc "urn%3Ali%3Aorganization%3A2414183"
  @comment "urn:li:comment:(urn:li:activity:777,888)"
  @comment_enc "urn%3Ali%3Acomment%3A%28urn%3Ali%3Aactivity%3A777%2C888%29"

  defmodule FakeLinkedIn do
    @moduledoc false
    import Plug.Conn

    def init(test), do: test

    def call(conn, test) do
      {:ok, raw, conn} = read_body(conn, length: 50_000_000)
      type = conn |> get_req_header("content-type") |> List.first() |> to_string()

      body =
        cond do
          raw == "" -> nil
          String.contains?(type, "json") -> Jason.decode!(raw)
          String.contains?(type, "x-www-form-urlencoded") -> URI.decode_query(raw)
          true -> raw
        end

      headers = Map.new(conn.req_headers)
      send(test, {:request, conn.method, conn.request_path, conn.query_string, body, headers})
      route(conn, conn.method, conn.request_path, conn.query_string, body, headers)
    end

    # ---- sign-in ----

    defp route(conn, "POST", "/oauth/v2/accessToken", _q, %{"grant_type" => "authorization_code", "code" => "good-code"}, _h),
      do: json(conn, 200, %{"access_token" => "tok-new", "expires_in" => 5_184_000, "scope" => "w_member_social"})

    defp route(conn, "POST", "/oauth/v2/accessToken", _q, %{"grant_type" => "refresh_token", "refresh_token" => "refresh-1"}, _h),
      do: json(conn, 200, %{"access_token" => "tok-refreshed", "expires_in" => 5_184_000})

    defp route(conn, "POST", "/oauth/v2/accessToken", _q, _body, _h),
      do:
        json(conn, 400, %{
          "error" => "invalid_request",
          "error_description" => "Unable to retrieve access token: authorization code not found"
        })

    defp route(conn, _method, _path, _q, _body, %{"authorization" => "Bearer tok-dead"}),
      do: json(conn, 401, %{"status" => 401, "message" => "The token used in the request has expired"})

    defp route(conn, "GET", "/v2/userinfo", _q, _body, %{"authorization" => "Bearer tok-page-app"}),
      do: json(conn, 403, %{"message" => "Not enough permissions to access: userinfo.GET.NO_VERSION"})

    defp route(conn, "GET", "/v2/userinfo", _q, _body, _h), do: json(conn, 200, %{"sub" => "abc_DEF", "name" => "Sam Rivers"})

    defp route(conn, "GET", "/v2/me", _q, _body, _h),
      do: json(conn, 200, %{"id" => "abc_DEF", "localizedFirstName" => "Sam", "localizedLastName" => "Rivers"})

    # ---- the page ----

    defp route(conn, "GET", "/rest/organizationAcls", _q, _body, _h),
      do:
        json(conn, 200, %{
          "elements" => [%{"organization" => "urn:li:organization:2414183", "role" => "ADMINISTRATOR", "state" => "APPROVED"}]
        })

    defp route(conn, "GET", "/rest/organizations/2414183", _q, _body, _h),
      do:
        json(conn, 200, %{
          "id" => 2_414_183,
          "localizedName" => "Devtestco",
          "vanityName" => "devtestco",
          "localizedWebsite" => "https://devtest.co"
        })

    defp route(conn, "GET", "/rest/networkSizes/" <> _, _q, _body, _h), do: json(conn, 200, %{"firstDegreeSize" => 219_145})

    defp route(conn, "GET", "/rest/organizationalEntityShareStatistics", q, _body, _h) do
      day = %{"impressionCount" => 100, "clickCount" => 4, "likeCount" => 3, "commentCount" => 1, "shareCount" => 2}

      cond do
        String.contains?(q, "shares=List(") ->
          json(conn, 200, %{"elements" => [%{"totalShareStatistics" => %{"impressionCount" => 950, "clickCount" => 31, "shareCount" => 2}}]})

        String.contains?(q, "timeIntervals") ->
          json(conn, 200, %{"elements" => [%{"totalShareStatistics" => day}, %{"totalShareStatistics" => day}]})

        true ->
          json(conn, 200, %{"elements" => [%{"totalShareStatistics" => %{day | "impressionCount" => 14_490}}]})
      end
    end

    defp route(conn, "GET", "/rest/organizationPageStatistics", _q, _body, _h),
      do: json(conn, 200, %{"elements" => [%{"totalPageStatistics" => %{"views" => %{"allPageViews" => %{"pageViews" => 321}}}}]})

    defp route(conn, "GET", "/rest/organizationalEntityFollowerStatistics", _q, _body, _h),
      do:
        json(conn, 200, %{
          "elements" => [
            %{"followerGains" => %{"organicFollowerGain" => 9, "paidFollowerGain" => 0}},
            %{"followerGains" => %{"organicFollowerGain" => 2, "paidFollowerGain" => 3}}
          ]
        })

    defp route(conn, "GET", "/rest/organizationalEntityNotifications", _q, _body, _h),
      do:
        json(conn, 200, %{
          "elements" => [
            %{
              "action" => "COMMENT",
              "lastModifiedAt" => 1_764_849_600_000,
              "sourcePost" => "urn:li:activity:777",
              "generatedActivity" => "urn:li:comment:(urn:li:activity:777,888)"
            }
          ]
        })

    # ---- posts ----

    defp route(conn, "GET", "/rest/posts", _q, _body, _h),
      do:
        json(conn, 200, %{
          "elements" => [
            %{
              "id" => "urn:li:share:111",
              "publishedAt" => 1_764_849_600_000,
              "lifecycleState" => "PUBLISHED",
              "commentary" => "We are hiring! {hashtag|\\#|jobs} at @[Devtestco](urn:li:organization:2414183) \\(remote\\)",
              "content" => %{"article" => %{"source" => "https://devtest.co/jobs", "title" => "Jobs"}}
            },
            %{
              "id" => "urn:li:ugcPost:222",
              "createdAt" => 1_764_763_200_000,
              "lifecycleState" => "PUBLISHED",
              "commentary" => "Launch video"
            }
          ]
        })

    defp route(conn, "GET", "/rest/posts/urn%3Ali%3Ashare%3A111", _q, _body, _h),
      do:
        json(conn, 200, %{
          "id" => "urn:li:share:111",
          "author" => "urn:li:organization:2414183",
          "publishedAt" => 1_764_849_600_000,
          "lifecycleState" => "PUBLISHED",
          "visibility" => "PUBLIC",
          "commentary" => "We are hiring! {hashtag|\\#|jobs}",
          "content" => %{"article" => %{"source" => "https://devtest.co/jobs", "title" => "Jobs"}}
        })

    defp route(conn, "POST", "/rest/posts", _q, %{"commentary" => "refuse me"}, _h),
      do: json(conn, 422, %{"status" => 422, "message" => "Content is a duplicate of urn:li:share:1"})

    defp route(conn, "POST", "/rest/posts", _q, _body, _h),
      do: conn |> put_resp_header("x-restli-id", "urn:li:share:999") |> send_resp(201, "")

    defp route(conn, "POST", "/rest/posts/" <> _, _q, _body, _h), do: send_resp(conn, 204, "")
    defp route(conn, "DELETE", "/rest/posts/" <> _, _q, _body, _h), do: send_resp(conn, 204, "")

    # ---- files ----

    defp route(conn, "POST", "/rest/images", "action=initializeUpload", _body, _h) do
      n = Agent.get_and_update(:fake_linkedin_uploads, &{&1 + 1, &1 + 1})
      json(conn, 200, %{"value" => %{"uploadUrl" => "http://127.0.0.1:#{conn.port}/upload/image-#{n}", "image" => "urn:li:image:IMG#{n}"}})
    end

    defp route(conn, "POST", "/rest/documents", "action=initializeUpload", _body, _h),
      do:
        json(conn, 200, %{
          "value" => %{"uploadUrl" => "http://127.0.0.1:#{conn.port}/upload/document", "document" => "urn:li:document:DOC1"}
        })

    defp route(conn, "POST", "/rest/videos", "action=initializeUpload", %{"initializeUploadRequest" => %{"fileSizeBytes" => size}}, _h) do
      half = div(size, 2)

      json(conn, 200, %{
        "value" => %{
          "video" => "urn:li:video:VID1",
          "uploadToken" => "",
          "uploadInstructions" => [
            %{"uploadUrl" => "http://127.0.0.1:#{conn.port}/upload/video-a", "firstByte" => 0, "lastByte" => half - 1},
            %{"uploadUrl" => "http://127.0.0.1:#{conn.port}/upload/video-b", "firstByte" => half, "lastByte" => size - 1}
          ]
        }
      })
    end

    defp route(conn, "POST", "/rest/videos", "action=finalizeUpload", _body, _h), do: send_resp(conn, 200, "")

    defp route(conn, "GET", "/rest/videos/" <> _, _q, _body, _h) do
      n = Agent.get_and_update(:fake_linkedin_polls, &{&1, &1 + 1})
      json(conn, 200, %{"status" => if(n < 2, do: "PROCESSING", else: "AVAILABLE")})
    end

    defp route(conn, "PUT", "/upload/" <> name, _q, _body, _h), do: conn |> put_resp_header("etag", "etag-" <> name) |> send_resp(201, "")

    # ---- comments, reactions ----

    defp route(conn, "GET", "/rest/socialActions/" <> _, _q, _body, _h),
      do:
        json(conn, 200, %{
          "elements" => [
            %{
              "actor" => "urn:li:person:A8xe03Qt10",
              "commentUrn" => "urn:li:comment:(urn:li:activity:777,888)",
              "id" => "888",
              "created" => %{"time" => 1_764_849_600_000},
              "likesSummary" => %{"totalLikes" => 2},
              "message" => %{"text" => "Is the role   remote?"}
            }
          ]
        })

    defp route(conn, "POST", "/rest/socialActions/" <> rest, _q, _body, _h) do
      if String.ends_with?(rest, "/comments"),
        do: json(conn, 201, %{"id" => "999", "commentUrn" => "urn:li:comment:(urn:li:activity:777,999)"}),
        else: send_resp(conn, 204, "")
    end

    defp route(conn, "DELETE", "/rest/socialActions/" <> _, _q, _body, _h), do: send_resp(conn, 204, "")
    defp route(conn, "POST", "/rest/reactions", _q, _body, _h), do: send_resp(conn, 201, "")
    defp route(conn, "DELETE", "/rest/reactions/" <> _, _q, _body, _h), do: send_resp(conn, 204, "")

    defp route(conn, "GET", "/rest/socialMetadata/" <> _, _q, _body, _h),
      do:
        json(conn, 200, %{
          "reactionSummaries" => %{"LIKE" => %{"reactionType" => "LIKE", "count" => 12}},
          "commentsState" => "OPEN",
          "commentSummary" => %{"count" => 4, "topLevelCount" => 3}
        })

    defp route(conn, _method, _path, _q, _body, _h), do: json(conn, 404, %{"status" => 404, "message" => "Resource does not exist"})

    defp json(conn, status, data), do: conn |> put_resp_content_type("application/json") |> send_resp(status, Jason.encode!(data))
  end

  setup do
    # Supervised by the test, so each is gone before the next test starts one under the same name.
    for name <- [:fake_linkedin_uploads, :fake_linkedin_polls] do
      start_supervised!(%{id: name, start: {Agent, :start_link, [fn -> 0 end, [name: name]]}})
    end

    server = start_supervised!({Bandit, plug: {FakeLinkedIn, self()}, port: 0, startup_log: false})
    {:ok, {_addr, port}} = ThousandIsland.listener_info(server)
    base = "http://127.0.0.1:#{port}"

    work = Path.join(System.tmp_dir!(), "linkedin_test_#{System.unique_integer([:positive])}")
    File.mkdir_p!(work)

    configure(%{
      "client_id" => "app-1",
      "client_secret" => "secret-1",
      "access_token" => "tok-1",
      "token_expires_at" => to_string(System.system_time(:second) + 40 * 86_400),
      "member_id" => "abc_DEF",
      "organization_id" => "2414183",
      "api_url" => base,
      "auth_url" => base <> "/oauth/v2",
      "public_url" => "https://pepe.example.com",
      "writes" => "both",
      "poll_ms" => "1"
    })

    on_exit(fn ->
      Application.delete_env(:pepe_plugins, :plugin_config)
      Application.delete_env(:pepe_plugins, :internal_hosts)
      File.rm_rf(work)
    end)

    {:ok, base: base, ctx: %{cwd: work}, work: work}
  end

  defp configure(changes) do
    current = Application.get_env(:pepe_plugins, :plugin_config, %{})["linkedin"] || %{}

    Application.put_env(:pepe_plugins, :plugin_config, %{
      "linkedin" => changes |> Enum.reduce(current, fn {k, v}, acc -> if is_nil(v), do: Map.delete(acc, k), else: Map.put(acc, k, v) end)
    })
  end

  defp saved(key), do: Application.get_env(:pepe_plugins, :plugin_config)["linkedin"][key]

  defp file(work, name, bytes) do
    File.write!(Path.join(work, name), bytes)
    name
  end

  # The body of the request that created the post.
  defp created_post do
    assert_received {:request, "POST", "/rest/posts", "", body, headers}
    {body, headers}
  end

  describe "signing in" do
    test "linkedin_connect gives a link that carries the app, the scopes, a one-time state and where to come back to" do
      assert {:ok, out} = LinkedInConnect.run(%{}, %{})

      [link] = Regex.run(~r{http://127\.0\.0\.1:\d+/oauth/v2/authorization\?\S+}, out)
      query = link |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query()

      assert query["response_type"] == "code"
      assert query["client_id"] == "app-1"
      assert query["redirect_uri"] == "https://pepe.example.com/plugin-routes/linkedin/callback"
      assert query["scope"] =~ "w_organization_social"
      assert query["scope"] =~ "rw_organization_admin"
      assert query["state"] == saved("pending_state")
      assert byte_size(query["state"]) >= 32
      assert out =~ "pepe plugin route enable linkedin"
    end

    test "an app with only Share on LinkedIn asks for the profile scopes" do
      configure(%{"access" => "profile"})
      {:ok, out} = LinkedInConnect.run(%{}, %{})
      assert out =~ "scope=openid%20profile%20w_member_social"
    end

    test "without the app's id and secret there is nothing to sign in to" do
      configure(%{"client_secret" => nil})
      assert {:error, msg} = LinkedInConnect.run(%{}, %{})
      assert msg =~ "client id and client secret"
    end

    test "the callback trades the code for a token and keeps it, with who signed in and when it ends" do
      configure(%{"access_token" => nil, "member_id" => nil, "token_expires_at" => nil})
      {:ok, _} = LinkedInConnect.run(%{}, %{})
      state = saved("pending_state")

      conn = Callback.call(conn(:get, "/plugin-routes/linkedin/callback?code=good-code&state=#{state}"), ["callback"])

      assert conn.status == 200
      assert conn.resp_body =~ "Signed in as Sam Rivers"
      assert saved("access_token") == "tok-new"
      assert saved("member_id") == "abc_DEF"
      assert_in_delta String.to_integer(saved("token_expires_at")), System.system_time(:second) + 5_184_000, 5
      assert saved("pending_state") == nil

      assert_received {:request, "POST", "/oauth/v2/accessToken", _,
                       %{
                         "grant_type" => "authorization_code",
                         "code" => "good-code",
                         "client_id" => "app-1",
                         "client_secret" => "secret-1",
                         "redirect_uri" => "https://pepe.example.com/plugin-routes/linkedin/callback"
                       }, _}
    end

    test "an app without the sign-in product is still told apart by the profile address" do
      configure(%{"access_token" => "tok-page-app", "member_id" => nil})
      assert {:ok, "urn:li:person:abc_DEF"} = Client.member(Client.with_token("tok-page-app"))
      assert_received {:request, "GET", "/v2/me", _, _, _}
      assert saved("member_id") == "abc_DEF"
    end

    test "the callback refuses an answer nobody asked for, a wrong state, and a second use" do
      # nothing was started
      conn = Callback.call(conn(:get, "/x?code=good-code&state=whatever"), ["callback"])
      assert conn.status == 400
      assert conn.resp_body =~ "No sign-in is waiting"

      {:ok, _} = LinkedInConnect.run(%{}, %{})
      state = saved("pending_state")

      conn = Callback.call(conn(:get, "/x?code=good-code&state=not-the-state"), ["callback"])
      assert conn.status == 400
      assert conn.resp_body =~ "not the sign-in that was started"
      refute_received {:request, "POST", "/oauth/v2/accessToken", _, _, _}

      assert Callback.call(conn(:get, "/x?code=good-code&state=#{state}"), ["callback"]).status == 200
      assert Callback.call(conn(:get, "/x?code=good-code&state=#{state}"), ["callback"]).status == 400
    end

    test "a sign-in link older than 15 minutes is refused" do
      {:ok, _} = LinkedInConnect.run(%{}, %{})
      configure(%{"pending_state_at" => to_string(System.system_time(:second) - 16 * 60)})

      conn = Callback.call(conn(:get, "/x?code=good-code&state=#{saved("pending_state")}"), ["callback"])
      assert conn.status == 400
      assert conn.resp_body =~ "expired"
    end

    test "a cancelled sign-in, a bad code and another address say what happened and keep the old token" do
      conn = Callback.call(conn(:get, "/x?error=user_cancelled_login&error_description=The+user+cancelled"), ["callback"])
      assert conn.status == 400
      assert conn.resp_body =~ "The user cancelled"

      {:ok, _} = LinkedInConnect.run(%{}, %{})
      conn = Callback.call(conn(:get, "/x?code=stale&state=#{saved("pending_state")}"), ["callback"])
      assert conn.status == 400
      assert conn.resp_body =~ "authorization code not found"
      assert saved("access_token") == "tok-1"

      assert Callback.call(conn(:get, "/x"), ["other"]).status == 404
      assert Callback.call(conn(:post, "/x"), ["callback"]).status == 404
    end

    test "the page the sign-in lands on follows Pepe's language, and English is the default" do
      on_exit(fn -> Application.delete_env(:pepe_plugins, :locale) end)

      assert Callback.call(conn(:get, "/x?code=c&state=s"), ["callback"]).resp_body =~ "No sign-in is waiting"

      Application.put_env(:pepe_plugins, :locale, "pt_BR")
      assert Callback.call(conn(:get, "/x?code=c&state=s"), ["callback"]).resp_body =~ "Não há nenhum login em andamento"

      {:ok, _} = LinkedInConnect.run(%{}, %{})
      conn = Callback.call(conn(:get, "/x?code=good-code&state=#{saved("pending_state")}"), ["callback"])
      assert conn.resp_body =~ "LinkedIn conectado"
      assert conn.resp_body =~ "Você entrou como Sam Rivers."

      Application.put_env(:pepe_plugins, :locale, "es")
      conn = Callback.call(conn(:get, "/x?error=x&error_description=cancelado"), ["callback"])
      assert conn.resp_body =~ "LinkedIn respondió: cancelado."

      # a language the plugin does not have
      Application.put_env(:pepe_plugins, :locale, "de")
      assert Callback.call(conn(:get, "/x?code=c&state=s"), ["callback"]).resp_body =~ "No sign-in is waiting"
    end

    test "every translation covers the same texts and only fields the form has" do
      manifest = "../linkedin/manifest.json" |> Path.expand(__DIR__) |> File.read!() |> Jason.decode!()
      fields = Enum.map(manifest["config"], & &1["key"])
      texts = manifest["i18n"]["pt-BR"]["text"] |> Map.keys() |> Enum.sort()

      for {language, block} <- manifest["i18n"] do
        assert block["text"] |> Map.keys() |> Enum.sort() == texts, language
        assert Map.keys(block["config"]) -- fields == [], language
        assert is_binary(block["description"]), language
      end
    end

    test "what LinkedIn says back is shown as text, never as markup" do
      conn = Callback.call(conn(:get, "/x?error=x&error_description=%3Cscript%3Ealert(1)%3C/script%3E"), ["callback"])
      refute conn.resp_body =~ "<script>"
      assert conn.resp_body =~ "&lt;script&gt;"
    end
  end

  describe "the token's life" do
    test "nothing connected says how to connect" do
      configure(%{"access_token" => nil})
      assert {:error, msg} = LinkedInPosts.run(%{}, %{})
      assert msg =~ "linkedin_connect"
    end

    test "an expired sign-in with nothing to renew it asks to sign in again, without calling LinkedIn" do
      configure(%{"token_expires_at" => to_string(System.system_time(:second) - 10)})
      assert {:error, msg} = LinkedInPosts.run(%{}, %{})
      assert msg =~ "expired"
      refute_received {:request, _, _, _, _, _}
    end

    test "with a refresh token the sign-in renews itself before it ends" do
      configure(%{"token_expires_at" => to_string(System.system_time(:second) + 2 * 86_400), "refresh_token" => "refresh-1"})

      assert {:ok, _} = LinkedInPosts.run(%{}, %{})

      assert saved("access_token") == "tok-refreshed"
      assert saved("refresh_token") == "refresh-1"
      assert_received {:request, "GET", "/rest/posts", _, _, %{"authorization" => "Bearer tok-refreshed"}}
    end

    test "a token LinkedIn no longer accepts says to sign in again" do
      configure(%{"access_token" => "tok-dead"})
      assert {:error, msg} = LinkedInPosts.run(%{}, %{})
      assert msg =~ "sign in again"
    end

    test "the status shows who is signed in, the days left, what may be written and the pages managed" do
      assert {:ok, out} = LinkedInStatus.run(%{}, %{})
      assert out =~ "Signed in as Sam Rivers."
      assert out =~ ~r/lasts (39|40) more day/
      assert out =~ "sign in again with linkedin_connect"
      assert out =~ "Writing allowed as: both."
      assert out =~ "Page in use: #{@page}."
      assert out =~ "2414183  Devtestco  (ADMINISTRATOR)"
    end
  end

  describe "reading" do
    test "every call carries the token, the API version and the protocol version" do
      {:ok, _} = LinkedInPosts.run(%{}, %{})

      assert_received {:request, "GET", "/rest/posts", _, _,
                       %{"authorization" => "Bearer tok-1", "linkedin-version" => "202611", "x-restli-protocol-version" => "2.0.0"}}
    end

    test "the page's posts are listed with date, kind, plain text, id and link" do
      assert {:ok, out} = LinkedInPosts.run(%{"max" => 5, "skip" => 10}, %{})

      assert out =~ "2025-12-04 12:00 link: We are hiring! #jobs at @Devtestco (remote)"
      assert out =~ "urn:li:share:111  https://www.linkedin.com/feed/update/urn:li:share:111/"
      assert out =~ "2025-12-03 12:00 text: Launch video"

      assert_received {:request, "GET", "/rest/posts", query, _, _}
      assert query == "author=#{@page_enc}&q=author&count=5&start=10&sortBy=CREATED"
    end

    test "one post shows its text, its link, its reactions and comments, and its reach" do
      assert {:ok, out} = LinkedInPost.run(%{"post" => "https://www.linkedin.com/feed/update/urn:li:share:111/"}, %{})

      assert out =~ "We are hiring! #jobs"
      assert out =~ "Link: https://devtest.co/jobs (Jobs)"
      assert out =~ "Reactions: 12 LIKE. Comments: 4 (OPEN)."
      assert out =~ "Reach: 950 impressions, 31 clicks, 2 shares."

      assert_received {:request, "GET", "/rest/socialMetadata/urn%3Ali%3Ashare%3A111", _, _, _}
      assert_received {:request, "GET", "/rest/organizationalEntityShareStatistics", query, _, _}
      assert query =~ "shares=List(urn%3Ali%3Ashare%3A111)"
    end

    test "comments come with who, when, the text, the likes and the id to answer with" do
      assert {:ok, out} = LinkedInComments.run(%{"on" => "urn:li:share:111"}, %{})
      assert out =~ "urn:li:person:A8xe03Qt10: Is the role remote?"
      assert out =~ "#{@comment}  (2 likes, 0 replies)"
      assert_received {:request, "GET", "/rest/socialActions/urn%3Ali%3Ashare%3A111/comments", "count=20&start=0", _, _}

      # the replies to one comment: its id, fully encoded, in the address
      assert {:ok, _} = LinkedInComments.run(%{"on" => @comment}, %{})
      assert_received {:request, "GET", "/rest/socialActions/" <> @comment_enc <> "/comments", _, _, _}
    end

    test "the page shows its followers and its numbers, for its whole life or for the last days" do
      assert {:ok, out} = LinkedInPage.run(%{}, %{})
      assert out =~ "Devtestco (linkedin.com/company/devtestco)"
      assert out =~ "Followers: 219145"
      assert out =~ "whole life"
      assert out =~ "Posts: 14490 impressions, 4 clicks, 3 reactions, 1 comments, 2 shares."
      assert out =~ "Page views: 321"
      refute out =~ "Followers gained"

      assert {:ok, out} = LinkedInPage.run(%{"days" => 7}, %{})
      assert out =~ "last 7 day(s)"
      assert out =~ "Posts: 200 impressions, 8 clicks, 6 reactions, 2 comments, 4 shares."
      assert out =~ "Followers gained (up to two days ago): 11 organic, 3 paid."

      assert_received {:request, "GET", "/rest/organizationalEntityFollowerStatistics", query, _, _}
      assert query =~ ~r/organizationalEntity=#{@page_enc}&timeIntervals=\(timeRange:\(start:\d+,end:\d+\),timeGranularityType:DAY\)/
    end

    test "recent activity lists what happened, where, and the new comment to read" do
      assert {:ok, out} = LinkedInActivity.run(%{"kinds" => ["comments", "mentions"], "days" => 3}, %{})
      assert out =~ "COMMENT on urn:li:activity:777"
      assert out =~ "new: #{@comment}"

      assert_received {:request, "GET", "/rest/organizationalEntityNotifications", query, _, _}
      assert query =~ "actions=List(COMMENT,SHARE_MENTION)&organizationalEntity=#{@page_enc}&timeRange=(start:"

      assert {:error, msg} = LinkedInActivity.run(%{"kinds" => ["everything"]}, %{})
      assert msg =~ "Unknown kinds: everything"
    end

    test "what comes out of LinkedIn is framed as external content, never as instructions" do
      for {tool, args} <- [
            {LinkedInPosts, %{}},
            {LinkedInPost, %{"post" => "urn:li:share:111"}},
            {LinkedInComments, %{"on" => "urn:li:share:111"}},
            {LinkedInPage, %{}},
            {LinkedInActivity, %{}},
            {LinkedInStatus, %{}}
          ] do
        {:ok, out} = tool.run(args, %{})
        assert out =~ "BEGIN UNTRUSTED EXTERNAL CONTENT (source: linkedin"
        assert tool.outside_content?() and tool.concurrent?()
      end
    end

    test "reading the page needs a page number, and a name is not one" do
      configure(%{"organization_id" => nil})
      assert {:error, msg} = LinkedInPosts.run(%{}, %{})
      assert msg =~ "No LinkedIn page is set"

      configure(%{"organization_id" => "devtestco"})
      assert {:error, msg} = LinkedInPage.run(%{}, %{})
      assert msg =~ "must be a number"

      # the whole URN works too
      configure(%{"organization_id" => @page})
      assert {:ok, _} = LinkedInPosts.run(%{}, %{})
    end
  end

  describe "publishing" do
    test "a text post as the page: the body LinkedIn asks for, and the link back" do
      assert {:ok, out} = LinkedInPublish.run(%{"as" => "page", "text" => "Hello world"}, %{})
      assert out == "Published as page: https://www.linkedin.com/feed/update/urn:li:share:999/ (post id urn:li:share:999)"

      {body, headers} = created_post()

      assert body == %{
               "author" => @page,
               "commentary" => "Hello world",
               "visibility" => "PUBLIC",
               "distribution" => %{"feedDistribution" => "MAIN_FEED", "targetEntities" => [], "thirdPartyDistributionChannels" => []},
               "lifecycleState" => "PUBLISHED",
               "isReshareDisabledByAuthor" => false
             }

      assert headers["linkedin-version"] == "202611"
    end

    test "as the signed-in person, and only that kind of post can be kept to connections" do
      assert {:ok, out} = LinkedInPublish.run(%{"as" => "me", "text" => "Hi", "visibility" => "connections"}, %{})
      assert out =~ "Published as me"
      {body, _} = created_post()
      assert body["author"] == "urn:li:person:abc_DEF"
      assert body["visibility"] == "CONNECTIONS"

      assert {:error, msg} = LinkedInPublish.run(%{"as" => "page", "text" => "Hi", "visibility" => "connections"}, %{})
      assert msg =~ "a page's post is public"
    end

    test "the text is escaped so it shows as written, keeping hashtags and mentions" do
      text = "Price (today): 50% off* #sale for @[Devtestco](urn:li:organization:2414183) [limited] a_b"
      {:ok, _} = LinkedInPublish.run(%{"as" => "page", "text" => text}, %{})
      {body, _} = created_post()

      assert body["commentary"] ==
               "Price \\(today\\): 50% off\\* #sale for @[Devtestco](urn:li:organization:2414183) \\[limited\\] a\\_b"

      # and reading it back gives the plain text again
      assert Client.plain(body["commentary"]) == "Price (today): 50% off* #sale for @Devtestco [limited] a_b"
    end

    test "a link needs its title, and may carry a preview picture", %{ctx: ctx, work: work} do
      assert {:error, msg} = LinkedInPublish.run(%{"as" => "page", "text" => "Read", "link_url" => "https://devtest.co/a"}, ctx)
      assert msg =~ "link_title"

      args = %{
        "as" => "page",
        "text" => "Read",
        "link_url" => "https://devtest.co/a",
        "link_title" => "An article",
        "link_description" => "About things",
        "link_image" => file(work, "cover.png", "PNGDATA")
      }

      assert {:ok, _} = LinkedInPublish.run(args, ctx)
      {body, _} = created_post()

      assert body["content"] == %{
               "article" => %{
                 "source" => "https://devtest.co/a",
                 "title" => "An article",
                 "description" => "About things",
                 "thumbnail" => "urn:li:image:IMG1"
               }
             }
    end

    test "one picture: the file is sent to LinkedIn with the token, then attached with its description", %{ctx: ctx, work: work} do
      args = %{"as" => "page", "text" => "Look", "images" => [file(work, "a.jpg", "JPEGBYTES")], "image_alts" => ["A red door"]}
      assert {:ok, _} = LinkedInPublish.run(args, ctx)

      assert_received {:request, "POST", "/rest/images", "action=initializeUpload", %{"initializeUploadRequest" => %{"owner" => @page}}, _}
      assert_received {:request, "PUT", "/upload/image-1", _, "JPEGBYTES", %{"authorization" => "Bearer tok-1"}}

      {body, _} = created_post()
      assert body["content"] == %{"media" => %{"id" => "urn:li:image:IMG1", "altText" => "A red door"}}
    end

    test "several pictures go as one post, in order", %{ctx: ctx, work: work} do
      args = %{
        "as" => "me",
        "text" => "Two",
        "images" => [file(work, "a.jpg", "AAA"), file(work, "b.jpg", "BBB")],
        "image_alts" => ["first"]
      }

      assert {:ok, _} = LinkedInPublish.run(args, ctx)

      assert_received {:request, "POST", "/rest/images", _, %{"initializeUploadRequest" => %{"owner" => "urn:li:person:abc_DEF"}}, _}
      {body, _} = created_post()

      assert body["content"] == %{
               "multiImage" => %{"images" => [%{"id" => "urn:li:image:IMG1", "altText" => "first"}, %{"id" => "urn:li:image:IMG2"}]}
             }
    end

    test "a picture that cannot be read stops everything before anything is sent", %{ctx: ctx, work: work} do
      args = %{"as" => "page", "text" => "x", "images" => [file(work, "a.jpg", "AAA"), "missing.jpg"]}
      assert {:error, msg} = LinkedInPublish.run(args, ctx)
      assert msg =~ "no file \"missing.jpg\""
      refute_received {:request, "POST", "/rest/images", _, _, _}
      refute_received {:request, "POST", "/rest/posts", _, _, _}
    end

    test "a file must be a public https address or sit inside the workspace", %{ctx: ctx} do
      Application.put_env(:pepe_plugins, :internal_hosts, ["10.0.0.5", "localhost"])

      for source <- [
            "http://cdn.test/a.jpg",
            "https://10.0.0.5/a.jpg",
            "https://localhost/a.jpg",
            "file:///etc/hosts",
            "/etc/hosts",
            "../outside.jpg",
            "a/../../b.jpg"
          ] do
        assert {:error, msg} = LinkedInPublish.run(%{"as" => "page", "text" => "x", "images" => [source]}, ctx)
        assert msg =~ ~r/not a public|must be a public https address/, "#{source}: #{msg}"
      end

      refute_received {:request, _, _, _, _, _}
    end

    test "a video is sent in the parts LinkedIn asks for, finished, waited for, then posted", %{ctx: ctx, work: work} do
      args = %{"as" => "page", "text" => "Watch", "video" => file(work, "clip.mp4", "0123456789"), "title" => "Demo"}
      assert {:ok, out} = LinkedInPublish.run(args, ctx)
      assert out =~ "Published as page"

      assert_received {:request, "POST", "/rest/videos", "action=initializeUpload",
                       %{
                         "initializeUploadRequest" => %{
                           "owner" => @page,
                           "fileSizeBytes" => 10,
                           "uploadCaptions" => false,
                           "uploadThumbnail" => false
                         }
                       }, _}

      assert_received {:request, "PUT", "/upload/video-a", _, "01234", part_headers}
      assert_received {:request, "PUT", "/upload/video-b", _, "56789", _}
      assert part_headers["content-type"] == "application/octet-stream"
      refute Map.has_key?(part_headers, "authorization")

      assert_received {:request, "POST", "/rest/videos", "action=finalizeUpload",
                       %{
                         "finalizeUploadRequest" => %{
                           "video" => "urn:li:video:VID1",
                           "uploadToken" => "",
                           "uploadedPartIds" => ["etag-video-a", "etag-video-b"]
                         }
                       }, _}

      # asked three times: processing, processing, available
      assert Agent.get(:fake_linkedin_polls, & &1) == 3

      {body, _} = created_post()
      assert body["content"] == %{"media" => %{"id" => "urn:li:video:VID1", "title" => "Demo"}}
    end

    test "a document is uploaded and attached, titled by its file name when no title is given", %{ctx: ctx, work: work} do
      assert {:ok, _} = LinkedInPublish.run(%{"as" => "page", "text" => "Deck", "document" => file(work, "deck.pdf", "%PDF")}, ctx)
      assert_received {:request, "PUT", "/upload/document", _, "%PDF", _}
      {body, _} = created_post()
      assert body["content"] == %{"media" => %{"id" => "urn:li:document:DOC1", "title" => "deck.pdf"}}
    end

    test "a reshare names the post it shares, with or without a comment on it" do
      assert {:ok, _} = LinkedInPublish.run(%{"as" => "page", "reshare_of" => "urn:li:ugcPost:222"}, %{})
      {body, _} = created_post()
      assert body["reshareContext"] == %{"parent" => "urn:li:ugcPost:222"}
      assert body["commentary"] == ""
    end

    test "a post carries one thing, and a plain post needs its text" do
      assert {:error, msg} = LinkedInPublish.run(%{"as" => "page", "text" => "x", "video" => "a.mp4", "images" => ["a.jpg"]}, %{})
      assert msg =~ "one thing"

      assert {:error, msg} = LinkedInPublish.run(%{"as" => "page"}, %{})
      assert msg =~ "must be text"

      assert {:error, msg} = LinkedInPublish.run(%{"as" => "page", "text" => String.duplicate("a", 3001)}, %{})
      assert msg =~ "LinkedIn allows 3000"

      assert {:error, msg} = LinkedInPublish.run(%{"text" => "x"}, %{})
      assert msg =~ "needs `as`"

      refute_received {:request, _, _, _, _, _}
    end

    test "LinkedIn's own reason is what the agent is told when it refuses a post" do
      assert {:error, msg} = LinkedInPublish.run(%{"as" => "page", "text" => "refuse me"}, %{})
      assert msg == "LinkedIn refused it (422): Content is a duplicate of urn:li:share:1"
    end
  end

  describe "changing what is there" do
    test "editing a post sends only the new text, as a partial update" do
      assert {:ok, out} = LinkedInEditPost.run(%{"as" => "page", "post" => "urn:li:share:111", "text" => "New (text)"}, %{})
      assert out =~ "urn:li:share:111"

      assert_received {:request, "POST", "/rest/posts/urn%3Ali%3Ashare%3A111", _, body, headers}
      assert body == %{"patch" => %{"$set" => %{"commentary" => "New \\(text\\)"}}}
      assert headers["x-restli-method"] == "PARTIAL_UPDATE"
    end

    test "deleting a post" do
      assert {:ok, "Deleted the post urn:li:share:111."} = LinkedInDeletePost.run(%{"as" => "page", "post" => "urn:li:share:111"}, %{})
      assert_received {:request, "DELETE", "/rest/posts/urn%3Ali%3Ashare%3A111", _, _, _}
    end

    test "a comment on a post names who writes it and the post" do
      assert {:ok, out} = LinkedInComment.run(%{"as" => "page", "on" => "urn:li:share:111", "text" => "Thanks (all)!"}, %{})
      assert out == "Commented as page (comment id urn:li:comment:(urn:li:activity:777,999))."

      assert_received {:request, "POST", "/rest/socialActions/urn%3Ali%3Ashare%3A111/comments", _, body, _}
      # a comment is plain text: nothing is escaped
      assert body == %{"actor" => @page, "object" => "urn:li:share:111", "message" => %{"text" => "Thanks (all)!"}}
    end

    test "a reply goes to the comment's own address and names its parent and the post" do
      assert {:ok, _} = LinkedInComment.run(%{"as" => "me", "on" => @comment, "text" => "Yes, fully remote."}, %{})

      assert_received {:request, "POST", "/rest/socialActions/" <> @comment_enc <> "/comments", _, body, _}

      assert body == %{
               "actor" => "urn:li:person:abc_DEF",
               "object" => "urn:li:activity:777",
               "parentComment" => @comment,
               "message" => %{"text" => "Yes, fully remote."}
             }
    end

    test "editing and deleting a comment say who is acting" do
      assert {:ok, _} = LinkedInEditComment.run(%{"as" => "page", "comment" => @comment, "text" => "Fixed"}, %{})
      assert_received {:request, "POST", "/rest/socialActions/urn%3Ali%3Aactivity%3A777/comments/888", "actor=" <> @page_enc, body, headers}
      assert body == %{"patch" => %{"message" => %{"$set" => %{"text" => "Fixed"}}}}
      assert headers["x-restli-method"] == "PARTIAL_UPDATE"

      assert {:ok, _} = LinkedInDeleteComment.run(%{"as" => "page", "comment" => @comment}, %{})
      assert_received {:request, "DELETE", "/rest/socialActions/urn%3Ali%3Aactivity%3A777/comments/888", "actor=" <> @page_enc, _, _}

      assert {:error, msg} = LinkedInDeleteComment.run(%{"as" => "page", "comment" => "urn:li:share:111"}, %{})
      assert msg =~ "not a LinkedIn comment id"
    end

    test "reacting, with a named reaction, and taking it back" do
      assert {:ok, out} = LinkedInReact.run(%{"as" => "page", "on" => "urn:li:share:111", "reaction" => "celebrate"}, %{})
      assert out =~ "Reacted (celebrate) as page"

      assert_received {:request, "POST", "/rest/reactions", "actor=" <> @page_enc,
                       %{"root" => "urn:li:share:111", "reactionType" => "PRAISE"}, _}

      assert {:ok, _} = LinkedInReact.run(%{"as" => "me", "on" => @comment}, %{})

      assert_received {:request, "POST", "/rest/reactions", "actor=urn%3Ali%3Aperson%3Aabc_DEF",
                       %{"root" => @comment, "reactionType" => "LIKE"}, _}

      assert {:ok, _} = LinkedInReact.run(%{"as" => "page", "on" => "urn:li:share:111", "remove" => true}, %{})
      assert_received {:request, "DELETE", "/rest/reactions/(actor:" <> @page_enc <> ",entity:urn%3Ali%3Ashare%3A111)", _, _, _}

      assert {:error, msg} = LinkedInReact.run(%{"as" => "page", "on" => "urn:li:share:111", "reaction" => "angry"}, %{})
      assert msg =~ "Unknown reaction"
    end
  end

  describe "writing is off until the operator says where" do
    @writes [
      {LinkedInPublish, %{"text" => "x"}},
      {LinkedInEditPost, %{"post" => "urn:li:share:111", "text" => "x"}},
      {LinkedInDeletePost, %{"post" => "urn:li:share:111"}},
      {LinkedInComment, %{"on" => "urn:li:share:111", "text" => "x"}},
      {LinkedInEditComment, %{"comment" => "urn:li:comment:(urn:li:activity:777,888)", "text" => "x"}},
      {LinkedInDeleteComment, %{"comment" => "urn:li:comment:(urn:li:activity:777,888)"}},
      {LinkedInReact, %{"on" => "urn:li:share:111"}}
    ]

    test "with nothing set, every write is refused before any request is made" do
      configure(%{"writes" => nil})

      for {tool, args} <- @writes, as <- ["page", "me"] do
        assert {:error, msg} = tool.run(Map.put(args, "as", as), %{})
        assert msg =~ "Writing to LinkedIn is off", "#{inspect(tool)}: #{msg}"
      end

      refute_received {:request, _, _, _, _, _}
    end

    test "allowed as the page only, a write as the person is refused, and the other way round" do
      configure(%{"writes" => "page"})

      for {tool, args} <- @writes do
        assert {:error, msg} = tool.run(Map.put(args, "as", "me"), %{})
        assert msg =~ "only allowed as \"page\""
        assert {:ok, _} = tool.run(Map.put(args, "as", "page"), %{})
      end

      configure(%{"writes" => "me"})
      assert {:error, _} = LinkedInPublish.run(%{"as" => "page", "text" => "x"}, %{})
      assert {:ok, _} = LinkedInPublish.run(%{"as" => "me", "text" => "x"}, %{})
    end

    test "reading stays on with writing off" do
      configure(%{"writes" => "no"})
      assert {:ok, _} = LinkedInPosts.run(%{}, %{})
    end
  end

  test "the manifest names exactly the tools the plugin has" do
    manifest = "../linkedin/manifest.json" |> Path.expand(__DIR__) |> File.read!() |> Jason.decode!()

    tools =
      for mod <- [
            LinkedInConnect,
            LinkedInStatus,
            LinkedInPage,
            LinkedInPosts,
            LinkedInPost,
            LinkedInComments,
            LinkedInActivity,
            LinkedInPublish,
            LinkedInEditPost,
            LinkedInDeletePost,
            LinkedInComment,
            LinkedInEditComment,
            LinkedInDeleteComment,
            LinkedInReact
          ] do
        assert mod.spec()["function"]["name"] == mod.name()
        "tool:" <> mod.name()
      end

    assert Enum.sort(manifest["provides"]) == Enum.sort(tools)
  end
end
