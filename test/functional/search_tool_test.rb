# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# The search tool: one query across the kinds of content Redmine's search box
# covers, limited to what the caller's roles and token let them view.
class SearchToolTest < Redmine::ControllerTest
  tests McpController
  fixtures :projects, :users, :email_addresses, :roles, :members, :member_roles, :enabled_modules,
           :issues, :issue_statuses, :trackers, :projects_trackers, :enumerations, :journals,
           :wikis, :wiki_pages, :wiki_contents, :news, :documents, :boards, :messages,
           :repositories, :changesets, :attachments, :custom_fields, :custom_values

  MANAGER = 2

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

  def test_finds_issues_and_wiki_pages_with_one_query_and_reports_counts_by_type
    Issue.find(1).update_columns(subject: 'Zeppelin printing fails')
    WikiContent.find_by(page_id: 1).update_columns(text: "h1. Docs\n\nAll about the zeppelin export.")

    found = search({ 'query' => 'zeppelin' })

    assert_equal 2, found['total_count']
    assert_equal({ 'issues' => 1, 'wiki_pages' => 1 }, found['count_by_type'])
    issue = found['results'].find { |row| row['type'].start_with?('issue') }
    assert_equal 1, issue['id']
    assert_equal 'http://test.host/issues/1', issue['url']
    assert_equal 'ecookbook', issue['project_identifier']
    assert_match(/Zeppelin printing fails/, issue['title'])
    page = found['results'].find { |row| row['type'] == 'wiki-page' }
    assert_equal 'http://test.host/projects/ecookbook/wiki/CookBook_documentation', page['url']
    assert_match(/zeppelin export/, page['excerpt'])
    assert_includes found['searched_types'], 'news'
  end

  def test_types_narrow_the_search
    Issue.find(1).update_columns(subject: 'Zeppelin printing fails')
    WikiContent.find_by(page_id: 1).update_columns(text: 'zeppelin')

    found = search({ 'query' => 'zeppelin', 'types' => %w[wiki_pages] })

    assert_equal %w[wiki_pages], found['searched_types']
    assert_equal ['wiki-page'], found['results'].map { |row| row['type'] }
  end

  def test_project_limits_the_search_and_subprojects_are_opt_in
    Issue.find(1).update_columns(subject: 'Zeppelin in the root')
    Issue.find(5).update_columns(subject: 'Zeppelin in a subproject') # issue 5 is in project 3, a child of 1

    assert_equal [1], search({ 'query' => 'zeppelin', 'project' => 'ecookbook' })['results'].map { |row| row['id'] }
    with_children = search({ 'query' => 'zeppelin', 'project' => 'ecookbook', 'include_subprojects' => true })
    assert_equal [1, 5], with_children['results'].map { |row| row['id'] }.sort
    assert_not_includes with_children['searched_types'], 'projects'
  end

  def test_all_words_titles_only_and_open_issues_only
    Issue.find(1).update_columns(subject: 'Zeppelin', description: 'airship')
    Issue.find(2).update_columns(subject: 'Balloon', description: 'zeppelin')
    Issue.find(8).update_columns(subject: 'Zeppelin closed') # issue 8 is closed

    ids = ->(arguments) { search({ 'types' => %w[issues] }.merge(arguments))['results'].map { |row| row['id'] }.sort }

    assert_equal [1], ids.call('query' => 'zeppelin airship')
    assert_equal [1, 2, 8], ids.call('query' => 'zeppelin airship', 'all_words' => false)
    assert_equal [1, 8], ids.call('query' => 'zeppelin', 'titles_only' => true)
    assert_equal [1, 2], ids.call('query' => 'zeppelin', 'open_issues_only' => true)
  end

  def test_results_are_paged
    Issue.where(id: [1, 2, 3]).update_all(subject: 'Zeppelin')

    first = search({ 'query' => 'zeppelin', 'types' => %w[issues], 'limit' => 2 })
    rest = search({ 'query' => 'zeppelin', 'types' => %w[issues], 'limit' => 2, 'offset' => 2 })

    assert_equal 3, first['total_count']
    assert first['has_more']
    assert_equal 2, first['results'].size
    assert_equal 1, rest['results'].size
    assert_empty first['results'].map { |row| row['id'] } & rest['results'].map { |row| row['id'] }
  end

  def test_a_long_text_comes_back_as_an_excerpt_around_the_match
    WikiContent.find_by(page_id: 1).update_columns(text: "#{'filler ' * 200}the zeppelin lands #{'more ' * 200}")

    row = search({ 'query' => 'zeppelin', 'types' => %w[wiki_pages] })['results'].first

    assert_operator row['excerpt'].length, :<, 320
    assert_includes row['excerpt'], 'the zeppelin lands'
    assert row['excerpt'].start_with?('...')
    assert row['excerpt'].end_with?('...')
  end

  def test_a_private_issue_and_a_project_the_caller_cannot_see_stay_out
    Issue.find(1).update_columns(subject: 'Zeppelin', is_private: true, author_id: 1, assigned_to_id: nil)
    Role.find(1).update!(issues_visibility: 'default')
    Issue.find(4).update_columns(subject: 'Zeppelin elsewhere')
    Project.find(2).update_column(:is_public, false)
    Member.where(user_id: MANAGER, project_id: 2).destroy_all

    assert_empty search({ 'query' => 'zeppelin', 'types' => %w[issues] })['results']
  end

  def test_a_role_without_the_view_permission_does_not_search_that_type
    WikiContent.find_by(page_id: 1).update_columns(text: 'zeppelin')
    Role.all.each { |role| role.remove_permission!(:view_wiki_pages) }

    found = search({ 'query' => 'zeppelin' })

    assert_not_includes found['searched_types'], 'wiki_pages'
    assert_empty found['results']
  end

  def test_an_oauth_token_searches_only_the_types_its_scopes_cover
    Issue.find(1).update_columns(subject: 'Zeppelin printing fails')
    WikiContent.find_by(page_id: 1).update_columns(text: 'zeppelin')
    News.find(1).update_columns(title: 'Zeppelin news')

    found = search({ 'query' => 'zeppelin' }, oauth: 'view_project view_issues')
    assert_equal %w[issues projects], found['searched_types'].sort
    assert_equal [1], found['results'].map { |row| row['id'] }

    found = search({ 'query' => 'zeppelin' }, oauth: 'view_project view_issues view_wiki_pages view_news')
    assert_equal({ 'issues' => 1, 'wiki_pages' => 1, 'news' => 1 }, found['count_by_type'])
  end

  def test_a_query_without_a_usable_word_and_types_the_caller_may_not_view_are_errors
    call('search', { 'query' => 'a' })
    assert_match(/two or more characters/, error_text)

    call('search', { 'query' => 'zeppelin', 'types' => %w[news] }, oauth: 'view_project view_issues')
    assert_match(/may not view/, error_text)
  end

  private

  def call(name, arguments, oauth: nil)
    @request.headers.merge!('Authorization' => nil, 'X-Redmine-API-Key' => nil)
    @request.headers.merge!(oauth ? oauth_headers(oauth) : { 'X-Redmine-API-Key' => User.find(MANAGER).api_key })
    post :handle, body: { jsonrpc: '2.0', id: 1, method: 'tools/call',
                          params: { 'name' => name, 'arguments' => arguments } }.to_json
    assert_response :success
  end

  def search(arguments, oauth: nil)
    call('search', arguments, oauth: oauth)
    assert_not json_body['result']['isError'], json_body['result']['content'].first['text']
    json_body['result']['structuredContent']
  end

  def oauth_headers(scopes)
    application = Doorkeeper::Application.create!(
      name: 'Search tool test', redirect_uri: 'https://client.example/callback', scopes: scopes
    )
    token = Doorkeeper::AccessToken.create!(
      application_id: application.id, resource_owner_id: MANAGER, scopes: scopes, expires_in: 7200
    )
    { 'Authorization' => "Bearer #{token.plaintext_token}" }
  end

  def error_text
    assert json_body.dig('result', 'isError'), response.body[0, 300]
    json_body['result']['content'].first['text']
  end

  def json_body = JSON.parse(response.body)
end
