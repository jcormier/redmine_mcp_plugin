# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# Old versions through get_wiki_page, and the parent of a page through
# create_wiki_page.
class WikiToolsTest < Redmine::ControllerTest
  tests McpController
  fixtures :projects, :users, :email_addresses, :roles, :members, :member_roles, :enabled_modules,
           :wikis, :wiki_pages, :wiki_contents, :wiki_content_versions, :attachments

  MANAGER = 2
  PAGE = 'CookBook_documentation' # three versions, no parent

  def setup
    Setting.rest_api_enabled = '1'
    Setting.plugin_redmine_mcp = RedmineMcp::Settings::DEFAULTS.merge('enabled' => '1', 'read_only' => '0')
    Setting.clear_cache
    User.current = nil
  end

  def teardown
    Setting.clear_cache
    User.current = nil
  end

  # --- get_wiki_page version ---------------------------------------------------

  def test_latest_version_is_returned_by_default_with_its_number_and_parent
    page = succeed('get_wiki_page', { 'project' => 'ecookbook', 'title' => 'Page_with_an_inline_image' })

    assert_equal page['latest_version'], page['version']
    assert_equal PAGE, page['parent']
    assert_nil succeed('get_wiki_page', { 'project' => 'ecookbook', 'title' => PAGE })['parent']
  end

  def test_an_old_version_is_returned_on_request
    old = WikiPage.find(1).content.versions.find_by(version: 2)
    page = succeed('get_wiki_page', { 'project' => 'ecookbook', 'title' => PAGE, 'version' => 2 })

    assert_equal 2, page['version']
    assert_equal 3, page['latest_version']
    assert_equal old.text, page['text']
    assert_equal 'Small update', page['comments']
    assert_not_equal WikiPage.find(1).content.text, page['text']
  end

  def test_a_version_that_does_not_exist_is_refused
    refuse(/has no version 9; the latest is 3/, 'get_wiki_page',
           { 'project' => 'ecookbook', 'title' => PAGE, 'version' => 9 })
  end

  def test_an_old_version_needs_view_wiki_edits
    Role.find(1).remove_permission!(:view_wiki_edits)

    refuse(/do not have permission/, 'get_wiki_page', { 'project' => 'ecookbook', 'title' => PAGE, 'version' => 2 })
    succeed('get_wiki_page', { 'project' => 'ecookbook', 'title' => PAGE })
  end

  def test_an_old_version_needs_the_view_wiki_edits_scope_from_an_oauth_token
    arguments = { 'project' => 'ecookbook', 'title' => PAGE, 'version' => 2 }

    with_settings rest_api_enabled: '1' do
      call_tool('get_wiki_page', arguments, oauth: 'view_project view_wiki_pages')
      assert_response :forbidden
      assert_match(/insufficient_scope/, response.headers['WWW-Authenticate'])

      call_tool('get_wiki_page', arguments, oauth: 'view_project view_wiki_pages view_wiki_edits')
      assert_response :success
      assert_equal 2, json_body['result']['structuredContent']['version']
    end
  end

  def test_view_wiki_edits_and_rename_wiki_pages_are_offered_but_not_requested_by_default
    assert_includes RedmineMcp::OauthScopes.offered_read_scopes, 'view_wiki_edits'
    assert_includes RedmineMcp::OauthScopes.offered_write_scopes, 'rename_wiki_pages'
    assert_not_includes RedmineMcp::OauthScopes.initial, 'view_wiki_edits'
    assert_not_includes RedmineMcp::OauthScopes.initial, 'rename_wiki_pages'
  end

  # --- create_wiki_page parent ------------------------------------------------

  def test_a_new_page_is_created_under_a_parent
    page = succeed('create_wiki_page', { 'project' => 'ecookbook', 'title' => 'MCP child', 'text' => 'x',
                                         'parent' => 'Another page' })

    assert_equal 'Another_page', page['parent']
    assert_equal 2, Project.find(1).wiki.find_page('MCP child').parent_id
  end

  def test_an_existing_page_is_moved_without_touching_its_text
    before = WikiPage.find(1).content.version
    page = succeed('create_wiki_page', { 'project' => 'ecookbook', 'title' => PAGE, 'parent' => 'Another_page' })

    assert_equal 'Another_page', page['parent']
    assert_equal 2, WikiPage.find(1).parent_id
    assert_equal before, WikiPage.find(1).content.version

    assert_nil succeed('create_wiki_page', { 'project' => 'ecookbook', 'title' => PAGE, 'parent' => 'none' })['parent']
    assert_nil WikiPage.find(1).parent_id
  end

  def test_moving_an_existing_page_needs_rename_wiki_pages_but_a_new_page_does_not
    Role.find(1).remove_permission!(:rename_wiki_pages)

    refuse(/rename_wiki_pages/, 'create_wiki_page', { 'project' => 'ecookbook', 'title' => PAGE,
                                                      'parent' => 'Another_page' })
    assert_nil WikiPage.find(1).parent_id
    # Naming the parent a page already has changes nothing and is allowed.
    succeed('create_wiki_page', { 'project' => 'ecookbook', 'title' => 'Child_1', 'text' => 'still here',
                                  'parent' => 'Another_page' })
    succeed('create_wiki_page', { 'project' => 'ecookbook', 'title' => 'MCP child', 'text' => 'x',
                                  'parent' => 'Another_page' })
  end

  def test_a_parent_must_exist_in_the_same_wiki_and_not_make_a_loop
    refuse(/No wiki page titled "Nowhere"/, 'create_wiki_page',
           { 'project' => 'ecookbook', 'title' => PAGE, 'parent' => 'Nowhere' })
    # Parent_page is in another project's wiki.
    refuse(/No wiki page titled "Parent_page"/, 'create_wiki_page',
           { 'project' => 'ecookbook', 'title' => PAGE, 'parent' => 'Parent_page' })
    refuse(/Could not save wiki page/, 'create_wiki_page',
           { 'project' => 'ecookbook', 'title' => 'Another_page', 'parent' => 'Child_1' })
    refuse(/parent must not be empty/, 'create_wiki_page',
           { 'project' => 'ecookbook', 'title' => PAGE, 'parent' => ' ' })
    assert_nil WikiPage.find(1).parent_id
    assert_nil WikiPage.find(2).parent_id
  end

  private

  def api_key_headers = { 'X-Redmine-API-Key' => User.find(MANAGER).api_key }

  def oauth_headers(scopes)
    application = Doorkeeper::Application.create!(
      name: 'Wiki tools test', redirect_uri: 'https://client.example/callback', scopes: scopes
    )
    token = Doorkeeper::AccessToken.create!(
      application_id: application.id, resource_owner_id: MANAGER, scopes: scopes, expires_in: 7200
    )
    { 'Authorization' => "Bearer #{token.plaintext_token}" }
  end

  def call_tool(name, arguments, oauth: nil)
    @request.headers.merge!('Authorization' => nil, 'X-Redmine-API-Key' => nil)
    @request.headers.merge!(oauth ? oauth_headers(oauth) : api_key_headers)
    post :handle, body: { jsonrpc: '2.0', id: 1, method: 'tools/call',
                          params: { 'name' => name, 'arguments' => arguments } }.to_json
  end

  def succeed(name, arguments)
    call_tool(name, arguments)
    assert_response :success
    assert_not json_body['result']['isError'], json_body['result']['content'].first['text']
    json_body['result']['structuredContent']
  end

  def refuse(message, name, arguments)
    call_tool(name, arguments)
    assert_response :success
    assert json_body.dig('result', 'isError'), "expected a tool error, got #{response.body[0, 300]}"
    assert_match message, json_body['result']['content'].first['text']
  end

  def json_body = JSON.parse(response.body)
end
