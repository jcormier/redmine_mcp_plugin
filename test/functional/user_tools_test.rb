# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# The user custom fields list_users and whoami return, and the list_users
# filter on them.
class UserToolsTest < Redmine::ControllerTest
  tests McpController
  fixtures :projects, :users, :email_addresses, :roles, :members, :member_roles, :enabled_modules,
           :custom_fields, :custom_values, :groups_users

  ADMIN = 1
  MANAGER = 2
  FIELD = 4 # "Phone number", a user string field, visible to all

  def setup
    Setting.rest_api_enabled = '1'
    Setting.plugin_redmine_mcp = RedmineMcp::Settings::DEFAULTS.merge('enabled' => '1')
    Setting.clear_cache
    User.current = nil
    # The container has redmine_plugin_user_visibility; most tests are about
    # core's rule alone.
    RedmineMcp::UserDetails.stubs(:policy).returns(nil)
    set_field(2, '555-0102')
    set_field(3, '555-0103')
    set_field(4, '')
  end

  def teardown
    Setting.clear_cache
    User.current = nil
  end

  def test_custom_fields_are_returned_only_on_request
    call('list_users', {})
    assert(structured['users'].none? { |row| row.key?('custom_fields') })

    call('list_users', { 'include_custom_fields' => true })
    assert_includes row_for(2)['custom_fields'], { 'id' => FIELD, 'name' => 'Phone number', 'value' => '555-0102' }
    # A field that is not filled in is listed too, so the names can be found.
    assert_includes row_for(4)['custom_fields'].map { |field| field['id'] }, FIELD
  end

  def test_filter_by_name_or_id_and_value
    assert_equal [2], ids({ 'custom_fields' => [{ 'name' => 'Phone number', 'value' => '555-0102' }] })
    assert_equal [2, 3], ids({ 'custom_fields' => [{ 'id' => FIELD, 'value' => %w[555-0102 555-0103] }] }).sort
    assert_empty ids({ 'custom_fields' => [{ 'id' => FIELD, 'value' => 'none' }] })
  end

  def test_filter_with_an_empty_value_matches_users_without_one
    unset = ids({ 'custom_fields' => [{ 'id' => FIELD, 'value' => '' }] })

    assert_includes unset, 4
    assert_not_includes unset, 2
  end

  def test_filter_combines_with_the_name_filter
    assert_equal [2], ids({ 'name' => 'jsmith', 'custom_fields' => [{ 'id' => FIELD, 'value' => %w[555-0102 555-0103] }] })
  end

  def test_a_field_hidden_from_the_caller_is_neither_returned_nor_filterable
    CustomField.find(FIELD).update!(visible: false)

    call('list_users', { 'include_custom_fields' => true })
    assert_empty(row_for(2)['custom_fields'].select { |field| field['id'] == FIELD })

    [{ 'id' => FIELD, 'value' => '555-0102' }, { 'name' => 'Phone number', 'value' => '555-0102' }].each do |entry|
      call('list_users', { 'custom_fields' => [entry] })
      assert json_body['result']['isError']
      assert_match(/No user custom field/, json_body['result']['content'].first['text'])
    end
  end

  def test_an_administrator_sees_and_filters_on_a_hidden_field
    CustomField.find(FIELD).update!(visible: false)

    call('list_users', { 'include_custom_fields' => true }, as: ADMIN)
    assert_includes row_for(2)['custom_fields'], { 'id' => FIELD, 'name' => 'Phone number', 'value' => '555-0102' }
    assert_equal [2], ids({ 'custom_fields' => [{ 'id' => FIELD, 'value' => '555-0102' }] }, as: ADMIN)
  end

  def test_a_project_custom_field_is_not_a_user_custom_field
    call('list_users', { 'custom_fields' => [{ 'id' => 3, 'value' => 'Stable' }] })

    assert json_body['result']['isError']
    assert_match(/No user custom field/, json_body['result']['content'].first['text'])
  end

  def test_whoami_returns_the_callers_own_visible_custom_fields
    call('whoami', {})
    assert_includes structured['custom_fields'], { 'id' => FIELD, 'name' => 'Phone number', 'value' => '555-0102' }

    CustomField.find(FIELD).update!(visible: false)
    call('whoami', {})
    assert_empty(structured['custom_fields'].select { |field| field['id'] == FIELD })
  end

  # --- with redmine_plugin_user_visibility -----------------------------------

  def test_the_visibility_plugin_limits_other_users_fields_to_staff
    RedmineMcp::UserDetails.stubs(:policy).returns(staff_only_plugin)

    call('list_users', { 'include_custom_fields' => true })
    assert_includes row_for(2)['custom_fields'], { 'id' => FIELD, 'name' => 'Phone number', 'value' => '555-0102' }
    others = structured['users'].reject { |row| row['id'] == 2 }
    assert others.any?
    assert(others.none? { |row| row.key?('custom_fields') })

    call('list_users', { 'include_custom_fields' => true }, as: ADMIN)
    assert_includes row_for(3)['custom_fields'], { 'id' => FIELD, 'name' => 'Phone number', 'value' => '555-0103' }
  end

  def test_the_visibility_plugin_keeps_a_filter_from_finding_other_users
    RedmineMcp::UserDetails.stubs(:policy).returns(staff_only_plugin)

    assert_empty ids({ 'custom_fields' => [{ 'id' => FIELD, 'value' => '555-0103' }] })
    assert_equal [2], ids({ 'custom_fields' => [{ 'id' => FIELD, 'value' => %w[555-0102 555-0103] }] })
    assert_equal [3], ids({ 'custom_fields' => [{ 'id' => FIELD, 'value' => '555-0103' }] }, as: ADMIN)
  end

  def test_whoami_keeps_the_callers_own_fields_under_the_visibility_plugin
    RedmineMcp::UserDetails.stubs(:policy).returns(staff_only_plugin)

    call('whoami', {})
    assert_includes structured['custom_fields'], { 'id' => FIELD, 'name' => 'Phone number', 'value' => '555-0102' }
  end

  private

  # redmine_plugin_user_visibility with no staff group set.
  def staff_only_plugin
    Module.new do
      def self.details_visible?(target, viewer) = viewer == target || sees_all_details?(viewer)
      def self.sees_all_details?(viewer) = viewer.admin?
    end
  end

  def set_field(user_id, value)
    CustomValue.where(customized_type: 'Principal', customized_id: user_id, custom_field_id: FIELD).delete_all
    CustomValue.create!(customized_type: 'Principal', customized_id: user_id, custom_field_id: FIELD, value: value)
  end

  def call(name, arguments, as: MANAGER)
    @request.headers.merge!('X-Redmine-API-Key' => User.find(as).api_key)
    post :handle, body: { jsonrpc: '2.0', id: 1, method: 'tools/call',
                          params: { 'name' => name, 'arguments' => arguments } }.to_json
    assert_response :success
  end

  def ids(arguments, as: MANAGER)
    call('list_users', arguments, as: as)
    assert_not json_body['result']['isError'], json_body['result']['content'].first['text']
    structured['users'].map { |row| row['id'] }
  end

  def row_for(id) = structured['users'].find { |row| row['id'] == id }
  def structured = json_body['result']['structuredContent']
  def json_body = JSON.parse(response.body)
end
