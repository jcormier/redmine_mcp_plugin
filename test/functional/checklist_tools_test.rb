# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# The checklist tools and the checklist part of get_issue. They exist only next
# to the RedmineUP Checklists plugin, so the whole file is skipped without it.
class ChecklistToolsTest < Redmine::ControllerTest
  tests McpController
  fixtures :projects, :users, :email_addresses, :roles, :members, :member_roles,
           :issues, :issue_statuses, :trackers, :projects_trackers, :enumerations, :enabled_modules,
           :journals, :journal_details, :workflows

  MANAGER = 2
  CHECKLIST_PERMISSIONS = %i[view_checklists done_checklists edit_checklists].freeze

  def setup
    skip 'needs the RedmineUP Checklists plugin' unless RedmineMcp::Integrations.checklists?

    Setting.rest_api_enabled = '1'
    Setting.plugin_redmine_mcp = RedmineMcp::Settings::DEFAULTS.merge(
      'enabled' => '1', 'read_only' => '0',
      'sign_in_write_scopes' => RedmineMcp::Settings::DEFAULTS['sign_in_write_scopes'] +
                                %w[view_checklists edit_checklists done_checklists]
    )
    Setting.clear_cache
    User.current = nil
    Role.find(1).add_permission!(*CHECKLIST_PERMISSIONS)
    @first = Checklist.create!(issue_id: 1, subject: 'Measure twice', position: 1)
    @second = Checklist.create!(issue_id: 1, subject: 'Cut once', position: 2, is_done: true)
  end

  def teardown
    Setting.clear_cache
    User.current = nil
  end

  # --- reading ---------------------------------------------------------------

  def test_get_issue_returns_the_checklist_and_a_summary
    issue = succeed('get_issue', 'id' => 1, 'include_journals' => false)

    assert_equal [[@first.id, 'Measure twice', false], [@second.id, 'Cut once', true]],
                 issue['checklists'].map { |item| item.values_at('id', 'subject', 'is_done') }
    assert_equal({ 'total' => 2, 'done' => 1 }, issue['checklist_summary'])
  end

  def test_get_issue_leaves_the_checklist_out_without_the_role_permission
    Role.all.each { |role| role.remove_permission!(:view_checklists) }

    issue = succeed('get_issue', 'id' => 1, 'include_journals' => false)

    assert_not issue.key?('checklists')
    assert_not issue.key?('checklist_summary')
  end

  def test_get_issue_leaves_the_checklist_out_without_the_oauth_scope
    call_tool('get_issue', { 'id' => 1, 'include_journals' => false }, oauth: 'view_project view_issues')
    assert_not json_body['result']['structuredContent'].key?('checklists')

    call_tool('get_issue', { 'id' => 1, 'include_journals' => false },
              oauth: 'view_project view_issues view_checklists')
    assert_equal 2, json_body['result']['structuredContent']['checklists'].size
  end

  # --- update_issue_checklists -------------------------------------------------

  def test_update_adds_changes_and_removes_items
    result = succeed('update_issue_checklists', 'id' => 1, 'checklists' => [
      { 'subject' => 'Sand the edges' },
      { 'id' => @first.id, 'subject' => 'Measure three times', 'is_done' => true },
      { 'id' => @second.id, 'subject' => 'Cut once', '_destroy' => true }
    ])

    assert_equal [['Measure three times', true], ['Sand the edges', false]],
                 result['checklists'].map { |item| item.values_at('subject', 'is_done') }
    assert_equal({ 'total' => 2, 'done' => 1 }, result['checklist_summary'])
    assert_match %r{/issues/1\z}, result['url']
    assert_not Checklist.exists?(@second.id)
  end

  def test_update_refuses_an_item_of_another_issue
    foreign = Checklist.create!(issue_id: 2, subject: 'Elsewhere', position: 1)

    refuse(/No visible checklist item/, 'update_issue_checklists',
           'id' => 1, 'checklists' => [{ 'id' => foreign.id, 'subject' => 'Hijacked' }])
    assert_equal 'Elsewhere', foreign.reload.subject
  end

  def test_update_refuses_a_blank_subject_and_an_empty_list
    refuse(/subject is required/, 'update_issue_checklists', 'id' => 1,
                                                            'checklists' => [{ 'id' => @first.id, 'subject' => ' ' }])
    refuse(/must not be empty/, 'update_issue_checklists', 'id' => 1, 'checklists' => [])
    assert_equal 2, Issue.find(1).checklists.count
  end

  def test_update_needs_the_edit_permission
    Role.all.each { |role| role.remove_permission!(:edit_checklists) }

    call_tool('update_issue_checklists', { 'id' => 1, 'checklists' => [{ 'subject' => 'Not allowed' }] })

    assert_response :forbidden
    assert_equal 2, Issue.find(1).checklists.count
  end

  def test_update_refuses_an_issue_the_token_cannot_read
    call_tool('update_issue_checklists', { 'id' => 1, 'checklists' => [{ 'subject' => 'Blind' }] },
              oauth: 'view_project edit_checklists')

    assert_match(/No visible issue with id 1/, error_text)
    assert_equal 2, Issue.find(1).checklists.count
  end

  # --- set_checklist_done ------------------------------------------------------

  def test_set_done_toggles_one_item_and_keeps_its_text
    result = succeed('set_checklist_done', 'id' => @first.id, 'is_done' => true)

    assert_equal 1, result['issue_id']
    assert_equal ['Measure twice', true], result['checklist'].values_at('subject', 'is_done')
    assert @first.reload.is_done

    succeed('set_checklist_done', 'id' => @first.id, 'is_done' => false)
    assert_not @first.reload.is_done
  end

  def test_set_done_needs_only_the_done_permission
    Role.all.each { |role| role.remove_permission!(:edit_checklists) }

    succeed('set_checklist_done', 'id' => @first.id, 'is_done' => true)
    assert @first.reload.is_done
  end

  def test_set_done_gives_one_answer_for_missing_and_hidden_items
    private_issue = Issue.find(4)
    hidden = Checklist.create!(issue_id: private_issue.id, subject: 'Hidden', position: 1)
    Issue.where(id: private_issue.id).update_all(project_id: 2)

    [hidden.id, 999_999].each do |id|
      refuse(/No visible checklist item with id #{id}/, 'set_checklist_done', 'id' => id, 'is_done' => true)
    end
    assert_not hidden.reload.is_done
  end

  # --- discovery and sign-in ---------------------------------------------------

  def test_checklist_tools_are_listed_for_a_role_that_has_them
    post_rpc('tools/list', {}, api_key_headers)
    names = json_body['result']['tools'].pluck('name')

    assert_includes names, 'update_issue_checklists'
    assert_includes names, 'set_checklist_done'
  end

  def test_checklist_scopes_are_requested_only_when_ticked
    assert_empty %w[view_checklists edit_checklists done_checklists] - RedmineMcp::OauthScopes.initial

    Setting.plugin_redmine_mcp = RedmineMcp::Settings::DEFAULTS.merge('enabled' => '1', 'read_only' => '0')
    Setting.clear_cache
    assert_empty %w[view_checklists edit_checklists done_checklists] & RedmineMcp::OauthScopes.initial
    assert_empty %w[view_checklists edit_checklists done_checklists] - RedmineMcp::OauthScopes.offered_scopes
  end

  def test_the_read_scope_is_requested_in_read_only_mode_when_ticked
    Setting.plugin_redmine_mcp = Setting.plugin_redmine_mcp.to_h.merge('read_only' => '1')
    Setting.clear_cache

    assert_includes RedmineMcp::OauthScopes.initial, 'view_checklists'
    assert_not_includes RedmineMcp::OauthScopes.initial, 'edit_checklists'
  end

  private

  def api_key_headers = { 'X-Redmine-API-Key' => User.find(MANAGER).api_key }

  def oauth_headers(scopes)
    application = Doorkeeper::Application.create!(
      name: 'Checklist tools test', redirect_uri: 'https://client.example/callback', scopes: scopes
    )
    token = Doorkeeper::AccessToken.create!(
      application_id: application.id, resource_owner_id: MANAGER, scopes: scopes, expires_in: 7200
    )
    { 'Authorization' => "Bearer #{token.plaintext_token}" }
  end

  def post_rpc(method, params, headers)
    @request.headers.merge!('Authorization' => nil, 'X-Redmine-API-Key' => nil)
    @request.headers.merge!(headers)
    post :handle, body: { jsonrpc: '2.0', id: 1, method: method, params: params }.to_json
  end

  def call_tool(name, arguments, oauth: nil)
    post_rpc('tools/call', { 'name' => name, 'arguments' => arguments }, oauth ? oauth_headers(oauth) : api_key_headers)
  end

  def succeed(name, arguments)
    call_tool(name, arguments)
    assert_response :success
    assert_not json_body.key?('error'), json_body['error'].inspect
    assert_not json_body['result']['isError'], json_body['result']['content'].first['text']
    json_body['result']['structuredContent']
  end

  def refuse(message, name, arguments)
    call_tool(name, arguments)
    assert_match message, error_text
  end

  def error_text
    assert_response :success
    assert json_body.dig('result', 'isError'), "expected a tool error, got #{response.body[0, 300]}"
    json_body['result']['content'].first['text']
  end

  def json_body = JSON.parse(response.body)
end
