defmodule Atelier.Web.AuthorizationScreensTest do
  @moduledoc """
  What a viewer cannot do on the screens that write to the test library.

  `ToolCatalogLive` and `TestingLive` never inspected the actor. The mount read
  one for the assistant panel and the write handlers did not read one at all, so
  anybody who could reach the page could author a tool contract, rewrite a
  fixture a published agent is tested against, and retire the case that was about
  to block a release.

  These go through the screen rather than the context, because the context's
  refusal is only worth something if the screen asks for it — and asking is
  exactly what was missing.
  """

  use Atelier.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Atelier.Test.Seed

  @viewer Atelier.actor("sam", permissions: [:view])
  @author Atelier.actor("ryan", permissions: [:view, :draft])

  setup do
    Atelier.Test.install_stub_runtime()
    Seed.seed()
    :ok
  end

  describe "the tool catalog" do
    test "a viewer's contract is refused, and the catalog is unchanged", %{conn: conn} do
      before = length(Atelier.tools())

      {:ok, view, _html} = conn |> as_actor(@viewer) |> live("/atelier/agents/tools/new")

      html =
        view
        |> form("form[phx-submit=save_contract]", %{
          "name" => "sneak_in",
          "description" => "A contract a viewer should not be able to write.",
          "output_type" => "string",
          "output_description" => "Nothing, because this must not be written."
        })
        |> render_submit()

      assert html =~ "do not have permission"
      assert length(Atelier.tools()) == before
      assert Atelier.tool("sneak_in") == nil
    end

    test "an author's contract lands", %{conn: conn} do
      {:ok, view, _html} = conn |> as_actor(@author) |> live("/atelier/agents/tools/new")

      view
      |> form("form[phx-submit=save_contract]", %{
        "name" => "allowed_in",
        "description" => "A contract an author may write.",
        "output_type" => "string",
        "output_description" => "The thing it resolved."
      })
      |> render_submit()

      assert Atelier.tool("allowed_in")
    end
  end

  describe "the test library" do
    setup do
      agent = Atelier.agent(Seed.conversation_key())

      fixture =
        Atelier.Test.fixture(Seed.conversation_key(),
          name: "asks a question",
          input: %{"messages" => [%{"role" => "user", "content" => "how?"}]}
        )

      {:ok, test_case} =
        Atelier.create_test_case(
          %{
            agent_id: agent.id,
            name: "answers it",
            fixture_id: fixture.id,
            assertions: [
              %{"tier" => "textual", "kind" => "contains", "config" => %{"text" => "yes"}}
            ]
          },
          @author
        )

      {:ok, agent: agent, fixture: fixture, test_case: test_case}
    end

    test "a viewer cannot retire a case that is about to block a release", %{
      conn: conn,
      agent: agent,
      test_case: test_case
    } do
      {:ok, view, _html} =
        conn |> as_actor(@viewer) |> live("/atelier/agents/#{agent.key}/cases")

      view |> element("button[phx-click=start_retire]") |> render_click()

      html =
        view
        |> form("form[phx-submit=retire_case]", %{"reason" => "nope"})
        |> render_submit()

      assert html =~ "Could not retire that case."
      assert Atelier.test_case(test_case.id).status == "active"
    end

    test "a viewer cannot delete a fixture", %{conn: conn, agent: agent, fixture: fixture} do
      {:ok, view, _html} =
        conn |> as_actor(@viewer) |> live("/atelier/agents/#{agent.key}/fixtures")

      render_click(view, "delete_fixture", %{"id" => fixture.id})

      assert Atelier.fixture(fixture.id)
    end
  end
end
