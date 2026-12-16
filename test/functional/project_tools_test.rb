# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# list_projects filters and the project custom fields list_projects and
# get_project return.
class ProjectToolsTest < Redmine::ControllerTest
  tests McpController
  fixtures :projects, :users, :email_addresses, :roles, :members, :member_roles, :enabled_modules,
           :trackers, :projects_trackers, :custom_fields, :custom_values, :issue_categories, :versions

  MANAGER = 2
  FIELD = 3 # "Development status", a project list field, visible to all

  def setup
    Setting.rest_api_enabled = '1'
    Setting.plugin_redmine_mcp = RedmineMcp::Settings::DEFAULTS.merge('enabled' => '1')
    Setting.clear_cache
    User.current = nil
  end

  def teardown
    Setting.clear_cache
    User.current = nil
  end

  def test_status_filter
    Project.find(1).update_column(:status, Project::STATUS_CLOSED)

    assert_equal [1], ids('status' => 'closed')
    assert_not_includes ids('status' => 'active'), 1
    assert_includes ids('status' => 'all'), 1
    assert_equal ids({}), ids('status' => 'all')
  end

  def test_archived_projects_are_never_listed
    Project.find(1).update_column(:status, Project::STATUS_ARCHIVED)

    assert_not_includes ids('status' => 'all'), 1
  end

  def test_parent_filter_lists_subprojects_at_any_depth_and_none_lists_roots
    visible = Project.visible(User.find(MANAGER))
    root = Project.find(1)

    assert_equal visible.where('lft > ? AND rgt < ?', root.lft, root.rgt).order(:lft).pluck(:id),
                 ids('parent' => 'ecookbook')
    assert_equal visible.where(parent_id: nil).order(:lft).pluck(:id), ids('parent' => 'none')
    assert_equal ids('parent' => 'ecookbook'), ids('parent' => 1)
  end

  def test_parent_filter_refuses_a_project_the_caller_cannot_see
    call('list_projects', 'parent' => 'no-such-project')

    assert json_body['result']['isError']
    assert_match(/No visible project/, json_body['result']['content'].first['text'])
  end

  def test_member_filter
    mine = User.find(MANAGER).memberships.pluck(:project_id)

    assert_equal [], ids('member' => true) - mine
    assert_not_empty ids('member' => true)
    assert_empty ids('member' => false) & mine
  end

  def test_public_filter
    assert(ids('is_public' => true).all? { |id| Project.find(id).is_public? })
    assert(ids('is_public' => false).none? { |id| Project.find(id).is_public? })
  end

  def test_custom_field_filter_by_name_or_id_and_value
    set_field(1, 'Stable')
    set_field(3, 'Beta')

    assert_equal [1], ids('custom_fields' => [{ 'name' => 'Development status', 'value' => 'Stable' }])
    assert_equal [1, 3], ids('custom_fields' => [{ 'id' => FIELD, 'value' => %w[Stable Beta] }])
    assert_empty ids('custom_fields' => [{ 'id' => FIELD, 'value' => 'Alpha' }])
  end

  def test_custom_field_filter_with_an_empty_value_matches_unset_projects
    Project.find_each { |project| set_field(project.id, 'Stable') }
    set_field(3, '')

    assert_equal [3], ids('custom_fields' => [{ 'id' => FIELD, 'value' => '' }])
  end

  def test_custom_field_filter_combines_with_the_other_filters
    set_field(1, 'Stable')
    set_field(3, 'Stable')

    assert_equal [3], ids('parent' => 'ecookbook', 'custom_fields' => [{ 'id' => FIELD, 'value' => 'Stable' }])
  end

  def test_a_hidden_custom_field_looks_like_a_missing_one
    CustomField.find(FIELD).update!(visible: false, role_ids: [])

    [{ 'id' => FIELD, 'value' => 'Stable' }, { 'id' => 999_999, 'value' => 'x' },
     { 'name' => 'Development status', 'value' => 'Stable' }].each do |entry|
      call('list_projects', 'custom_fields' => [entry])
      assert json_body['result']['isError'], entry.inspect
      assert_match(/No project custom field/, json_body['result']['content'].first['text'])
    end
  end

  def test_custom_field_entry_needs_exactly_one_of_id_or_name
    call('list_projects', 'custom_fields' => [{ 'id' => FIELD, 'name' => 'Development status', 'value' => 'x' }])

    assert_match(/exactly one of id or name/, json_body['result']['content'].first['text'])
  end

  def test_custom_field_values_are_returned_on_request_and_by_get_project
    set_field(1, 'Stable')

    call('list_projects', 'name' => 'ecookbook', 'include_custom_fields' => true)
    row = structured['projects'].find { |project| project['id'] == 1 }
    assert_includes row['custom_fields'], { 'id' => FIELD, 'name' => 'Development status', 'value' => 'Stable' }

    call('list_projects', 'name' => 'ecookbook')
    assert_not structured['projects'].first.key?('custom_fields')

    call('get_project', 'project' => 'ecookbook')
    assert_includes structured['custom_fields'],
                    { 'id' => FIELD, 'name' => 'Development status', 'value' => 'Stable' }
  end

  def test_get_project_reports_the_text_formatting
    with_settings text_formatting: 'common_mark' do
      call('get_project', 'project' => 'ecookbook')

      assert_equal({ 'issues' => 'common_mark', 'wiki' => 'common_mark' }, structured['text_formatting'])
    end
  end

  def test_hidden_custom_field_values_are_not_returned
    set_field(1, 'Stable')
    CustomField.find(FIELD).update!(visible: false, role_ids: [])

    call('get_project', 'project' => 'ecookbook')

    assert_empty(structured['custom_fields'].select { |field| field['id'] == FIELD })
  end

  private

  def set_field(project_id, value)
    CustomValue.where(customized_type: 'Project', customized_id: project_id, custom_field_id: FIELD).delete_all
    CustomValue.create!(customized_type: 'Project', customized_id: project_id, custom_field_id: FIELD, value: value)
  end

  def call(name, arguments)
    @request.headers.merge!('X-Redmine-API-Key' => User.find(MANAGER).api_key)
    post :handle, body: { jsonrpc: '2.0', id: 1, method: 'tools/call',
                          params: { 'name' => name, 'arguments' => arguments } }.to_json
    assert_response :success
  end

  def ids(arguments)
    call('list_projects', arguments)
    assert_not json_body['result']['isError'], json_body['result']['content'].first['text']
    structured['projects'].map { |project| project['id'] }
  end

  def structured = json_body['result']['structuredContent']
  def json_body = JSON.parse(response.body)
end
