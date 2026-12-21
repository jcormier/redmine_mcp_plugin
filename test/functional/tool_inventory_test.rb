# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# Covers the read-only tool inventory decided in ticket 04: the new catalog,
# version, and group tools; the reshaped get_issue payload; the stripped
# enumerations; and the two new non-destructive write tools. Everything runs
# through a mounted MCP::Server so the public tool boundary is exercised, never
# the tool bodies directly.
class RedmineMcpToolInventoryTest < ActiveSupport::TestCase
  fixtures :projects, :users, :email_addresses, :roles, :members, :member_roles,
           :groups_users, :issues, :issue_statuses, :trackers, :enumerations,
           :issue_categories, :projects_trackers, :enabled_modules, :journals, :journal_details, :versions, :wikis,
           :wiki_pages, :wiki_contents, :custom_fields, :custom_fields_projects,
           :custom_fields_trackers, :custom_values

  BASE_URL = 'https://redmine.test/sub'

  def setup
    Setting.plugin_redmine_mcp = RedmineMcp::Settings::DEFAULTS.merge('read_only' => '1')
    Setting.clear_cache
  end

  def teardown
    Setting.clear_cache
  end

  # --- list_statuses --------------------------------------------------------

  def test_list_statuses_returns_the_catalog_with_is_closed
    result = call_as(User.find(1), 'list_statuses')[:result]

    assert_not result[:isError]
    statuses = result[:structuredContent][:statuses]
    assert statuses.present?
    assert(statuses.all? { |s| s.key?(:id) && s.key?(:name) && [true, false].include?(s[:is_closed]) })
  end

  # --- list_enumerations no longer carries statuses -------------------------

  def test_list_enumerations_drops_statuses_and_keeps_trackers_and_priorities
    result = call_as(User.find(1), 'list_enumerations')[:result]

    assert_not result[:isError]
    payload = result[:structuredContent]
    assert payload[:trackers].present?
    assert payload[:priorities].present?
    assert_not payload.key?(:issue_statuses), 'statuses moved to list_statuses'
  end

  # --- list_versions --------------------------------------------------------

  def test_list_versions_lists_a_projects_versions
    result = call_as(User.find(1), 'list_versions', 'project' => 'ecookbook')[:result]

    assert_not result[:isError]
    names = result[:structuredContent][:versions].map { |v| v[:name] }
    assert_includes names, '1.0'
  end

  def test_list_versions_omits_time_totals_unless_requested
    result = call_as(User.find(1), 'list_versions', 'project' => 'ecookbook')[:result]

    assert(result[:structuredContent][:versions].none? { |v| v.key?(:spent_hours) })
  end

  # --- get_group: non-admin read path, builtin excluded, typed members ------

  def test_get_group_resolves_by_name_with_typed_members
    result = call_as(User.find(1), 'get_group', 'group' => 'A Team', 'include_users' => true)[:result]

    assert_not result[:isError]
    group = result[:structuredContent]
    assert_equal 'Group', group[:type]
    assert group[:users].present?
    assert(group[:users].all? { |u| u[:type] == 'User' && u.key?(:id) })
    assert_includes group[:users].map { |u| u[:id] }, 8
  end

  def test_get_group_omits_users_by_default
    result = call_as(User.find(1), 'get_group', 'group' => 'A Team')[:result]

    assert_not result[:isError]
    assert_not result[:structuredContent].key?(:users)
  end

  def test_get_group_filters_members_through_user_visibility
    Role.update_all(users_visibility: 'all')
    group = Group.find(10)
    group.users << User.find(2)
    User.find(8).lock!
    caller = User.find(2)
    assert group.visible?(caller)
    assert_not User.find(8).visible?(caller)

    result = call_as(caller, 'get_group', 'group' => group.id, 'include_users' => true)[:result]

    assert_not result[:isError]
    assert_includes result[:structuredContent][:users].map { |member| member[:id] }, caller.id
    assert_not_includes result[:structuredContent][:users].map { |member| member[:id] }, 8
  end

  def test_get_group_allows_administrators_to_see_locked_members
    User.find(8).lock!

    result = call_as(User.find(1), 'get_group', 'group' => 10, 'include_users' => true)[:result]

    assert_not result[:isError]
    assert_includes result[:structuredContent][:users].map { |member| member[:id] }, 8
  end

  # A builtin group must be unreachable: Group.givable excludes it, so the
  # lookup fails with the same not-found wording as a missing group.
  def test_get_group_does_not_resolve_builtin_groups
    result = call_as(User.find(1), 'get_group', 'group' => 'Non member users')[:result]

    assert result[:isError]
    assert_match(/No group matching/, result[:content].first[:text])
  end

  # With users_visibility narrowed, a group outside every visible project is
  # invisible to dlopper (3), by name and by id, with not-found wording. The
  # admin still resolves it, so the refusal is visibility rather than absence.
  def test_get_group_refuses_groups_outside_users_visibility
    Role.update_all(users_visibility: 'members_of_visible_projects')
    hidden = Group.create!(lastname: 'Hidden Team')

    [hidden.name, hidden.id].each do |identifier|
      result = call_as(User.find(3), 'get_group', 'group' => identifier, 'include_users' => true)[:result]

      assert result[:isError]
      assert_match(/No group matching/, result[:content].first[:text])
    end
    assert_not call_as(User.find(1), 'get_group', 'group' => hidden.id)[:result][:isError]
  end

  # --- get_issue reshaped payload -------------------------------------------

  def test_get_issue_returns_typed_identities_and_closed_on_and_status_object
    result = call_as(User.find(1), 'get_issue', 'id' => 1)[:result]

    assert_not result[:isError]
    payload = result[:structuredContent]
    assert_equal 'User', payload[:author][:type]
    assert payload[:author][:id].present?
    assert payload[:status].key?(:is_closed)
    assert payload.key?(:closed_on)
  end

  def test_get_issue_journal_actor_is_a_typed_identity
    result = call_as(User.find(1), 'get_issue', 'id' => 1, 'include_journals' => true)[:result]

    journals = result[:structuredContent][:journals]
    assert journals.present?, 'issue 1 has journals'
    assert(journals.all? { |j| j[:user].nil? || j[:user][:type] == 'User' })
  end

  def test_get_issue_includes_are_opt_in
    without = call_as(User.find(1), 'get_issue', 'id' => 1)[:result][:structuredContent]
    assert_not without.key?(:relations)
    assert_not without.key?(:children)
    assert_not without.key?(:attachments)
    # attachments_count is part of the normal shape even when the metadata page
    # is not requested, so a caller knows whether paging it is worthwhile.
    assert without.key?(:attachments_count)

    with = call_as(User.find(1), 'get_issue', 'id' => 1, 'include_relations' => true,
                   'include_children' => true, 'include_attachments' => true)[:result][:structuredContent]
    assert with.key?(:relations)
    assert with.key?(:children)
    assert with.key?(:attachments)
    assert with[:attachments].key?(:total_count), 'the attachments include is a pagination envelope'
    assert with[:attachments].key?(:items)
  end

  # include_spent_hours requires view_time_entries; the override folds it into
  # the invocation's required permissions.
  def test_get_issue_spent_hours_demands_view_time_entries
    assert_includes RedmineMcp::Tools::GetIssue.required_permissions({ 'include_spent_hours' => true }),
                    :view_time_entries
    assert_includes RedmineMcp::Tools::GetIssue.required_permissions({ 'include_watchers' => true }),
                    :view_issue_watchers
    assert_not_includes RedmineMcp::Tools::GetIssue.required_permissions({}), :view_time_entries
  end

  # --- new write tools: discovery and annotations ---------------------------

  def test_new_write_tools_are_hidden_in_read_only_mode
    names = tools_list(build_server(User.find(1))).map { |t| t[:name] }

    assert_not_includes names, 'create_version'
    assert_not_includes names, 'create_wiki_page'
  end

  def test_create_wiki_page_advertises_idempotent_non_destructive_write
    annotations = RedmineMcp::Tools::CreateWikiPage.to_h[:annotations]

    assert_not annotations[:readOnlyHint]
    assert_not annotations[:destructiveHint]
    assert annotations[:idempotentHint], 'an upsert is idempotent'
  end

  def test_create_version_is_a_non_idempotent_non_destructive_write
    annotations = RedmineMcp::Tools::CreateVersion.to_h[:annotations]

    assert_not annotations[:readOnlyHint]
    assert_not annotations[:destructiveHint]
    assert_not annotations[:idempotentHint], 'create-only is not idempotent'
  end

  # --- new write tools: execution with read-only off ------------------------

  def test_create_version_creates_when_permitted
    with_read_only_off do
      result = call_as(User.find(1), 'create_version', 'project' => 'ecookbook', 'name' => 'MCP Milestone')[:result]

      assert_not result[:isError], result[:content]&.first&.dig(:text)
      assert result[:structuredContent][:id].present?
      assert_equal 'open', result[:structuredContent][:status]
    end
  end

  def test_create_version_allows_wider_sharing_where_core_does
    with_read_only_off do
      manager = call_as(User.find(2), 'create_version', 'project' => 'ecookbook', 'name' => 'MCP Tree',
                                                        'sharing' => 'tree')[:result]
      assert_not manager[:isError], manager[:content]&.first&.dig(:text)
      assert_equal 'tree', manager[:structuredContent][:sharing]

      admin = call_as(User.find(1), 'create_version', 'project' => 'ecookbook', 'name' => 'MCP System',
                                                      'sharing' => 'system')[:result]
      assert_not admin[:isError], admin[:content]&.first&.dig(:text)
      assert_equal 'system', admin[:structuredContent][:sharing]
    end
  end

  # --- update_version -----------------------------------------------------------

  def test_update_version_changes_only_the_fields_given
    version = Version.find(3)
    name = version.name

    with_read_only_off do
      row = content_as(User.find(2), 'update_version', 'id' => 3, 'status' => 'closed', 'due_date' => '2031-02-03',
                                                       'description' => 'MCP edit')

      assert_equal 'closed', row[:status]
      assert_equal '2031-02-03', row[:due_date]
      assert_equal name, version.reload.name
      assert_equal 'MCP edit', version.description
      assert version.closed?

      row = content_as(User.find(2), 'update_version', 'id' => 3, 'status' => 'open', 'due_date' => 'none',
                                                       'name' => 'MCP renamed')
      assert_equal 'open', row[:status]
      assert_not row.key?(:due_date)
      assert_equal 'MCP renamed', version.reload.name
      assert_nil version.due_date
    end
  end

  def test_update_version_refuses_bad_input_and_changes_nothing
    with_read_only_off do
      { { 'id' => 3 } => /Give at least one of/,
        { 'id' => 3, 'name' => ' ' } => /name must not be empty/,
        { 'id' => 3, 'due_date' => 'soon' } => /due_date must be an ISO-8601 date/,
        { 'id' => 999_999, 'name' => 'x' } => /No visible version/ }.each do |arguments, message|
        result = call_as(User.find(2), 'update_version', arguments)[:result]
        assert result[:isError], arguments.inspect
        assert_match message, result[:content].first[:text]
      end
      assert_equal '2.0', Version.find(3).name
    end
  end

  def test_update_version_needs_manage_versions_on_the_versions_own_project
    with_read_only_off do
      # Version 7 is shared system-wide from project 2: usable in ecookbook,
      # where jsmith manages versions, but changed only from its own project.
      own = Version.find(7).project
      (User.find(2).roles_for_project(own) - User.find(2).roles_for_project(Project.find(1)))
        .each { |role| role.remove_permission!(:manage_versions) }
      if User.find(2).allowed_to?(:manage_versions, own)
        Member.where(project_id: own.id, user_id: 2).destroy_all
        own.update_column(:is_public, false)
      end
      assert User.find(2).allowed_to?(:manage_versions, Project.find(1))
      result = call_as(User.find(2), 'update_version', 'id' => 7, 'name' => 'Mine now')[:result]
      assert result[:isError]
      assert_not_equal 'Mine now', Version.find(7).name

      Role.find(1).remove_permission!(:manage_versions)
      # With the permission gone from every role the tool is not offered at all.
      result = call_as(User.find(2), 'update_version', 'id' => 3, 'name' => 'Mine now')[:result]
      assert result.nil? || result[:isError]
      assert_equal '2.0', Version.find(3).name
    end
  end

  def test_update_version_applies_the_sharing_limits_of_create_version
    with_read_only_off do
      result = call_as(User.find(2), 'update_version', 'id' => 3, 'sharing' => 'system')[:result]
      assert result[:isError]
      assert_match(/may not share.*"system"/, result[:content].first[:text])
      assert_equal 'none', Version.find(3).sharing

      assert_equal 'system', content_as(User.find(1), 'update_version', 'id' => 3, 'sharing' => 'system')[:sharing]
    end
  end

  def test_update_version_is_refused_in_read_only_mode
    result = call_as(User.find(2), 'update_version', 'id' => 3, 'name' => 'x')[:result]

    assert result.nil? || result[:isError]
    assert_equal '2.0', Version.find(3).name
  end

  def test_create_wiki_page_upserts_when_permitted
    with_read_only_off do
      result = call_as(User.find(1), 'create_wiki_page',
                       'project' => 'ecookbook', 'title' => 'McpSurfaceRefactor', 'text' => 'hello')[:result]

      assert_not result[:isError], result[:content]&.first&.dig(:text)
      assert result[:structuredContent][:created]
      assert_equal 'McpSurfaceRefactor', result[:structuredContent][:title]
    end
  end

  # Core sets these limits in its controller, not in the model.
  def test_create_version_refuses_sharing_the_user_may_not_grant
    manager = User.find(2)
    subproject = Project.find(3)
    Member.create!(project: subproject, principal: manager, role_ids: [1]) unless manager.member_of?(subproject)
    Member.where(project_id: subproject.root.id, user_id: manager.id).destroy_all
    manager = User.find(2)

    with_read_only_off do
      assert_no_difference 'Version.count' do
        %w[system tree hierarchy].each do |sharing|
          result = call_as(manager, 'create_version',
                           'project' => subproject.identifier, 'name' => 'Wide', 'sharing' => sharing)[:result]
          assert result[:isError], sharing
          assert_match(/may not share.*"#{sharing}".*none, descendants/, result[:content].first[:text])
        end
      end

      created = content_as(manager, 'create_version',
                           'project' => subproject.identifier, 'name' => 'Narrow', 'sharing' => 'descendants')
      assert_equal 'descendants', created[:sharing]
      assert_equal 'system', content_as(User.find(1), 'create_version',
                                        'project' => subproject.identifier, 'name' => 'Wide', 'sharing' => 'system')[:sharing]
    end
  end

  # --- wiki pages that moved ------------------------------------------------

  def test_create_wiki_page_does_not_follow_a_redirect_into_another_project
    page = moved_wiki_page(to: 2)
    user = User.find(3)
    Role.find(2).add_permission!(:edit_wiki_pages, :view_wiki_pages)
    assert_not page.visible?(user)

    with_read_only_off do
      assert_no_difference 'WikiPage.count' do
        [user, User.find(1)].each do |caller|
          result = call_as(caller, 'create_wiki_page',
                           'project' => 'ecookbook', 'title' => 'Moving', 'text' => 'overwritten')[:result]
          assert result[:isError]
          assert_match(/moved to another project/, result[:content].first[:text])
        end
      end
    end
    assert_equal 'original', page.content.reload.text
  end

  def test_create_wiki_page_follows_a_rename_within_the_project
    page = wiki_page('Old name')
    page.title = 'New name'
    page.save!

    with_read_only_off do
      written = content_as(User.find(1), 'create_wiki_page',
                           'project' => 'ecookbook', 'title' => 'Old name', 'text' => 'changed')
      assert_equal ['New_name', false], written.values_at(:title, :created)
    end
    assert_equal 'changed', page.content.reload.text
  end

  def test_get_wiki_page_names_the_project_a_moved_page_is_in
    page = moved_wiki_page(to: 2)

    found = content_as(User.find(1), 'get_wiki_page', 'project' => 'ecookbook', 'title' => 'Moving')

    assert_equal 'onlinestore', found[:project_identifier]
    assert_equal "#{BASE_URL}/projects/onlinestore/wiki/Moving", found[:url]

    Role.find(2).add_permission!(:view_wiki_pages)
    assert_not page.visible?(User.find(3))
    assert call_as(User.find(3), 'get_wiki_page', 'project' => 'ecookbook', 'title' => 'Moving')[:result][:isError]
  end

  # Redmine reads a blank title as the start page.
  def test_create_wiki_page_refuses_a_blank_title
    with_read_only_off do
      assert_no_difference 'WikiContentVersion.count' do
        ['', '  '].each do |title|
          result = call_as(User.find(1), 'create_wiki_page',
                           'project' => 'ecookbook', 'title' => title, 'text' => 'overwritten')[:result]
          assert result[:isError]
          assert_match(/title must not be empty/, result[:content].first[:text])
        end
      end
    end
  end

  # --- get_project ----------------------------------------------------------

  def test_get_project_returns_versions_and_categories_only_to_those_who_may_view_issues
    user = User.find(2)
    project = content_as(user, 'get_project', 'project' => 'ecookbook')
    assert_includes project[:versions].pluck(:name), '1.0'
    assert_includes project[:issue_categories].pluck(:name), 'Printing'

    # Run directly: building a server resets the OAuth scopes set here.
    user.oauth_scope = %i[view_project]
    assert_issue_metadata_withheld(user)

    Role.all.each { |role| role.remove_permission!(:view_issues) }
    assert_issue_metadata_withheld(User.find(2))
  end

  # --- web links ------------------------------------------------------------

  def test_read_tools_link_each_record
    user = User.find(1)
    assert_equal "#{BASE_URL}/issues/1", content_as(user, 'get_issue', 'id' => 1)[:url]
    assert_equal "#{BASE_URL}/projects/ecookbook", content_as(user, 'get_project', 'project' => 1)[:url]

    { 'search_issues' => [:issues, ->(row) { "issues/#{row[:id]}" }],
      'list_projects' => [:projects, ->(row) { "projects/#{row[:identifier]}" }],
      'list_versions' => [:versions, ->(row) { "versions/#{row[:id]}" }],
      'list_wiki_pages' => [:pages, ->(row) { "projects/ecookbook/wiki/#{ERB::Util.url_encode(row[:title])}" }] }
      .each do |name, (key, path)|
      rows = content_as(user, name, name == 'list_projects' ? {} : { 'project' => 'ecookbook' })[key]

      assert rows.any?, name
      rows.each { |row| assert_equal "#{BASE_URL}/#{path.call(row)}", row[:url], name }
    end
  end

  def test_write_tools_link_the_record_they_wrote
    User.current = user = User.find(1)
    with_read_only_off do
      issue = content_as(user, 'create_issue', 'project' => 'ecookbook', 'tracker' => 'Bug', 'subject' => 'Linked')
      assert_equal "#{BASE_URL}/issues/#{issue[:id]}", issue[:url]
      assert_equal issue[:url], content_as(user, 'update_issue', 'id' => issue[:id], 'subject' => 'Renamed')[:url]
      assert_equal issue[:url], content_as(user, 'add_issue_note', 'id' => issue[:id], 'notes' => 'Hi')[:url]

      version = content_as(user, 'create_version', 'project' => 'ecookbook', 'name' => 'Linked')
      assert_equal "#{BASE_URL}/versions/#{version[:id]}", version[:url]
    end
  ensure
    User.current = nil
  end

  def test_wiki_links_escape_the_title_and_route_to_the_page
    user = User.find(1)
    with_read_only_off do
      written = content_as(user, 'create_wiki_page',
                           'project' => 'ecookbook', 'title' => 'Árlista 100%', 'text' => 'hello')
      assert_equal "#{BASE_URL}/projects/ecookbook/wiki/%C3%81rlista_100%25", written[:url]
      assert_equal written[:url],
                   content_as(user, 'get_wiki_page', 'project' => 'ecookbook', 'title' => written[:title])[:url]

      route = Rails.application.routes.recognize_path(written[:url].delete_prefix(BASE_URL))
      assert_equal({ controller: 'wiki', action: 'show', project_id: 'ecookbook', id: written[:title].b }, route)
    end
  end

  def test_links_fall_back_to_the_configured_host_without_a_request_address
    with_settings(protocol: 'https', host_name: 'configured.example.com/redmine') do
      tool = RedmineMcp::Tools::GetIssue.new(User.find(1))
      assert_equal 'https://configured.example.com/redmine/issues/1', tool.run('id' => 1).structured_content[:url]
    end
  end

  # create_wiki_page is gated on edit_wiki_pages per project, not a global role.
  # dlopper (3) is a member of ecookbook (wiki module enabled), so the module gate
  # passes; stripping edit_wiki_pages from their role leaves only the per-project
  # permission denial, which is what this exercises.
  def test_create_wiki_page_honors_per_project_authorize
    Role.find(2).remove_permission!(:edit_wiki_pages)

    with_read_only_off do
      result = call_as(User.find(3), 'create_wiki_page',
                       'project' => 'ecookbook', 'title' => 'Nope', 'text' => 'x')[:result]

      assert result[:isError]
      assert_match(/permission/i, result[:content].first[:text])
    end
  end

  # edit_wiki_pages must not be enough to overwrite a protected page; core also
  # requires protect_wiki_pages there (WikiPage#editable_by?).
  def test_create_wiki_page_refuses_protected_page_without_protect_permission
    page = protected_ecookbook_page
    Role.find(2).add_permission!(:edit_wiki_pages)
    Role.find(2).remove_permission!(:protect_wiki_pages)

    with_read_only_off do
      result = call_as(User.find(3), 'create_wiki_page',
                       'project' => 'ecookbook', 'title' => page.title, 'text' => 'overwritten')[:result]

      assert result[:isError]
      assert_match(/permission/i, result[:content].first[:text])
    end
    assert_not_equal 'overwritten', page.content.reload.text
  end

  def test_create_wiki_page_updates_protected_page_with_protect_permission
    page = protected_ecookbook_page
    Role.find(2).add_permission!(:edit_wiki_pages, :protect_wiki_pages)

    with_read_only_off do
      result = call_as(User.find(3), 'create_wiki_page',
                       'project' => 'ecookbook', 'title' => page.title, 'text' => 'overwritten')[:result]

      assert_not result[:isError], result[:content]&.first&.dig(:text)
      assert_not result[:structuredContent][:created]
    end
    assert_equal 'overwritten', page.content.reload.text
  end

  # --- list_issue_custom_fields ---------------------------------------------

  def test_list_issue_custom_fields_is_listed_in_read_only_mode
    assert_includes tools_list(build_server(User.find(2))).map { |t| t[:name] }, 'list_issue_custom_fields'
  end

  def test_list_issue_custom_fields_describes_the_trackers_fields
    result = call_as(User.find(2), 'list_issue_custom_fields',
                     'project' => 'ecookbook', 'tracker' => 'Bug')[:result]

    assert_not result[:isError], result[:content]&.first&.dig(:text)
    payload = result[:structuredContent]
    assert_equal 'ecookbook', payload[:project_identifier]
    assert_equal 'Bug', payload[:tracker]
    database = payload[:custom_fields].find { |f| f[:id] == 1 }
    assert_equal 'Database', database[:name]
    assert_equal 'list', database[:field_format]
    assert_equal false, database[:required]
    assert_equal false, database[:multiple]
    assert_equal %w[MySQL PostgreSQL Oracle], database[:possible_values].map { |v| v[:value] }
    assert_equal %w[MySQL PostgreSQL Oracle], database[:possible_values].map { |v| v[:label] }
    searchable = payload[:custom_fields].find { |f| f[:id] == 2 }
    assert_nil searchable[:possible_values], 'free-text fields have no value list'
  end

  def test_list_issue_custom_fields_omits_fields_not_assigned_to_the_tracker
    result = call_as(User.find(2), 'list_issue_custom_fields',
                     'project' => 'ecookbook', 'tracker' => 'Support request')[:result]

    assert_not result[:isError], result[:content]&.first&.dig(:text)
    assert_not_includes result[:structuredContent][:custom_fields].pluck(:id), 1
  end

  def test_list_issue_custom_fields_reports_is_required_fields_as_required
    CustomField.find(1).update!(is_required: true)

    result = call_as(User.find(2), 'list_issue_custom_fields',
                     'project' => 'ecookbook', 'tracker' => 'Bug')[:result]

    assert result[:structuredContent][:custom_fields].find { |f| f[:id] == 1 }[:required]
  end

  def test_list_issue_custom_fields_reports_workflow_required_fields_as_required
    WorkflowPermission.create!(tracker_id: 1, old_status_id: 1, role_id: 1,
                               field_name: '2', rule: 'required')

    result = call_as(User.find(2), 'list_issue_custom_fields',
                     'project' => 'ecookbook', 'tracker' => 'Bug')[:result]

    assert result[:structuredContent][:custom_fields].find { |f| f[:id] == 2 }[:required]
  end

  # Developers (role 2) must not learn about a field visible to managers only.
  def test_list_issue_custom_fields_hides_role_restricted_fields
    hidden = manager_only_issue_field

    developer = call_as(User.find(3), 'list_issue_custom_fields',
                        'project' => 'ecookbook', 'tracker' => 'Bug')[:result]
    manager = call_as(User.find(2), 'list_issue_custom_fields',
                      'project' => 'ecookbook', 'tracker' => 'Bug')[:result]

    assert_not_includes developer[:structuredContent][:custom_fields].pluck(:id), hidden.id
    assert_includes manager[:structuredContent][:custom_fields].pluck(:id), hidden.id
  end

  def test_list_issue_custom_fields_honors_per_project_authorize
    result = call_as(User.find(3), 'list_issue_custom_fields', 'project' => 'subproject2')[:result]

    assert result[:isError]
    assert_match(/permission/i, result[:content].first[:text])
  end

  def test_list_issue_custom_fields_rejects_unknown_tracker
    result = call_as(User.find(2), 'list_issue_custom_fields',
                     'project' => 'ecookbook', 'tracker' => 'Nope')[:result]

    assert result[:isError]
    assert_match(/no tracker named/i, result[:content].first[:text])
  end

  # --- create_issue custom_fields -------------------------------------------

  def test_create_issue_sets_a_custom_field_by_name
    result = create_issue_as(User.find(2), custom_fields: [{ 'name' => 'Database', 'value' => 'PostgreSQL' }])

    assert_not result[:isError], result[:content]&.first&.dig(:text)
    issue = Issue.find(result[:structuredContent][:id])
    assert_equal 'PostgreSQL', issue.custom_field_value(CustomField.find(1))
    database = result[:structuredContent][:custom_fields].find { |f| f[:id] == 1 }
    assert_equal 'PostgreSQL', database[:value]
  end

  def test_create_issue_sets_a_custom_field_by_id
    result = create_issue_as(User.find(2), custom_fields: [{ 'id' => 1, 'value' => 'Oracle' }])

    assert_not result[:isError], result[:content]&.first&.dig(:text)
    assert_equal 'Oracle', Issue.find(result[:structuredContent][:id]).custom_field_value(CustomField.find(1))
  end

  def test_create_issue_maps_an_enumeration_label_to_its_stored_id
    field = enumeration_issue_field
    maintenance = field.enumerations.find_by(name: 'Maintenance')

    result = create_issue_as(User.find(2), custom_fields: [{ 'name' => 'Ticket type', 'value' => 'Maintenance' }])

    assert_not result[:isError], result[:content]&.first&.dig(:text)
    issue = Issue.find(result[:structuredContent][:id])
    assert_equal maintenance.id.to_s, issue.custom_field_value(field)
  end

  def test_create_issue_rejects_a_value_outside_the_allowed_list
    assert_no_difference 'Issue.count' do
      result = create_issue_as(User.find(2), custom_fields: [{ 'name' => 'Database', 'value' => 'Access' }])

      assert result[:isError]
      assert_match(/Database.*not included in the list/i, result[:content].first[:text])
    end
  end

  def test_create_issue_requires_required_custom_fields
    CustomField.find(1).update!(is_required: true)

    assert_no_difference 'Issue.count' do
      result = create_issue_as(User.find(2))

      assert result[:isError]
      assert_match(/Database cannot be blank/i, result[:content].first[:text])
    end
  end

  def test_create_issue_rejects_unusable_custom_field_entries
    hidden = manager_only_issue_field
    other_tracker = IssueCustomField.create!(name: 'Feature only', field_format: 'string', is_for_all: true,
                                             tracker_ids: [2])
    bad_entries = {
      'unknown name' => [{ 'name' => 'Nope', 'value' => 'x' }],
      'unknown id' => [{ 'id' => 999_999, 'value' => 'x' }],
      'field not on the tracker' => [{ 'id' => other_tracker.id, 'value' => 'x' }],
      'role-hidden field' => [{ 'id' => hidden.id, 'value' => 'x' }],
      'duplicate field' => [{ 'name' => 'Database', 'value' => 'Oracle' }, { 'id' => 1, 'value' => 'MySQL' }],
      'neither id nor name' => [{ 'value' => 'x' }],
      'both id and name' => [{ 'id' => 1, 'name' => 'Database', 'value' => 'MySQL' }],
      'array for a single-value field' => [{ 'name' => 'Database', 'value' => %w[MySQL Oracle] }]
    }

    bad_entries.each do |label, entries|
      assert_no_difference 'Issue.count', label do
        result = create_issue_as(User.find(3), custom_fields: entries)

        assert result[:isError], "#{label} must be rejected"
      end
    end
  end

  def test_create_issue_without_custom_fields_still_works
    result = create_issue_as(User.find(2))

    assert_not result[:isError], result[:content]&.first&.dig(:text)
  end

  private

  def create_issue_as(user, custom_fields: nil)
    arguments = { 'project' => 'ecookbook', 'tracker' => 'Bug', 'subject' => 'MCP custom fields' }
    arguments['custom_fields'] = custom_fields if custom_fields
    # McpController sets User.current after authenticating; Issue#safe_attributes=
    # reads it, so the tool needs it set the same way here.
    User.current = user
    with_read_only_off { call_as(user, 'create_issue', arguments)[:result] }
  ensure
    User.current = nil
  end

  def enumeration_issue_field
    field = IssueCustomField.create!(name: 'Ticket type', field_format: 'enumeration', is_for_all: true,
                                     tracker_ids: [1])
    %w[Feature Maintenance].each_with_index do |name, index|
      field.enumerations.create!(name: name, position: index + 1)
    end
    field
  end

  def manager_only_issue_field
    IssueCustomField.create!(name: 'Managers only', field_format: 'string', is_for_all: true,
                             tracker_ids: [1], visible: false, role_ids: [1])
  end

  def assert_issue_metadata_withheld(user)
    project = RedmineMcp::Tools::GetProject.new(user).run('project' => 'ecookbook').structured_content
    assert_not project.key?(:versions)
    assert_not project.key?(:issue_categories)
    assert_includes project[:trackers].pluck(:name), 'Bug'
  end

  def wiki_page(title)
    page = WikiPage.new(wiki: Project.find(1).wiki, title: title)
    page.save_with_content(WikiContent.new(page: page, text: 'original', author: User.find(1)))
    page
  end

  # Leaves a redirect behind in ecookbook, as the rename form does.
  def moved_wiki_page(to:)
    EnabledModule.create!(project_id: to, name: 'wiki') unless Project.find(to).module_enabled?(:wiki)
    page = wiki_page('Moving')
    page.wiki = Project.find(to).wiki
    page.save!
    WikiPage.find(page.id)
  end

  def protected_ecookbook_page
    page = Project.find_by(identifier: 'ecookbook').wiki.pages.first
    page.update_column(:protected, true)
    page
  end

  def build_server(user)
    RedmineMcp::McpServer.build(
      tools: RedmineMcp::Registry.all.select { |tool| tool.available_to?(user, oauth_scopes: nil) },
      server_context: { user: user, auth: { mode: :api_key }, base_url: BASE_URL }
    )
  end

  def call_as(user, name, arguments = {})
    build_server(user).handle(
      { jsonrpc: '2.0', id: 2, method: 'tools/call', params: { name: name, arguments: arguments } }
    )
  end

  def content_as(user, name, arguments = {})
    result = call_as(user, name, arguments)[:result]
    assert_not result[:isError], result[:content]&.first&.dig(:text)
    result[:structuredContent]
  end

  def tools_list(server)
    server.handle({ jsonrpc: '2.0', id: 1, method: 'tools/list', params: {} })[:result][:tools]
  end

  def with_read_only_off
    Setting.plugin_redmine_mcp = RedmineMcp::Settings::DEFAULTS.merge('read_only' => '0')
    Setting.clear_cache
    yield
  ensure
    Setting.plugin_redmine_mcp = RedmineMcp::Settings::DEFAULTS.merge('read_only' => '1')
    Setting.clear_cache
  end
end
