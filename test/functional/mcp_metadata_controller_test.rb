# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

class McpMetadataControllerTest < Redmine::ControllerTest
  tests McpMetadataController

  def setup
    Setting.plugin_redmine_mcp =
      RedmineMcp::Settings::DEFAULTS.merge(
        'enabled' => '1',
        'auth_oauth2' => '1',
        'dcr_enabled' => '1'
      )
    Setting.clear_cache
  end

  def teardown
    Setting.clear_cache
  end

  def test_authorization_server_advertises_registration_when_dcr_is_enabled
    get :authorization_server

    assert_response :success
    assert_equal 'http://test.host/oauth/registration', JSON.parse(response.body)['registration_endpoint']
  end

  def test_metadata_keeps_a_sub_path_known_only_from_the_request
    @request.set_header('SCRIPT_NAME', '/redmine')

    get :protected_resource
    metadata = JSON.parse(response.body)
    assert_equal 'http://test.host/redmine/mcp', metadata['resource']
    assert_equal ['http://test.host/redmine'], metadata['authorization_servers']

    get :authorization_server
    assert_equal 'http://test.host/redmine/oauth/token', JSON.parse(response.body)['token_endpoint']
  end

  def test_authorization_server_advertises_the_registration_auth_methods
    get :authorization_server

    assert_response :success
    assert_equal %w[none client_secret_basic client_secret_post],
                 JSON.parse(response.body)['token_endpoint_auth_methods_supported']
  end

  def test_protected_resource_advertises_only_the_bootstrap_scopes
    get :protected_resource

    assert_response :success
    # The read bootstrap, not the full provider scope set and no write scopes
    # while read-only mode is on. See OAUTH_BOOTSTRAP_SCOPES.
    assert_equal %w[view_issues view_project view_wiki_pages view_issue_watchers view_time_entries
                    view_private_notes],
                 JSON.parse(response.body)['scopes_supported']
  end

  def test_protected_resource_adds_write_scopes_when_writes_are_enabled
    Setting.plugin_redmine_mcp = Setting.plugin_redmine_mcp.merge('read_only' => '0')

    get :protected_resource

    assert_response :success
    assert_equal RedmineMcp::OauthScopes.initial, JSON.parse(response.body)['scopes_supported']
    assert_includes JSON.parse(response.body)['scopes_supported'], 'add_issues'
  end

  def test_authorization_server_advertises_provider_supported_scopes
    get :authorization_server

    assert_response :success
    assert_includes JSON.parse(response.body)['scopes_supported'], 'add_issues'
  end

  def test_authorization_server_scope_failure_falls_back_to_bootstrap_scopes
    # Rails 8 loads routes on the first request, and the plugin's routes read the
    # Doorkeeper configuration, so load them before it starts to fail.
    get :authorization_server
    Doorkeeper.stubs(:config).raises(StandardError, 'configuration unavailable')

    get :authorization_server

    assert_response :success
    assert_equal %w[view_issues view_project view_wiki_pages view_issue_watchers view_time_entries
                    view_private_notes],
                 JSON.parse(response.body)['scopes_supported']
  end

  def test_authorization_server_omits_registration_when_dcr_is_disabled
    Setting.plugin_redmine_mcp =
      RedmineMcp::Settings::DEFAULTS.merge('enabled' => '1', 'auth_oauth2' => '1', 'dcr_enabled' => '0')
    Setting.clear_cache

    get :authorization_server

    assert_response :success
    assert_not JSON.parse(response.body).key?('registration_endpoint')
  end
end
