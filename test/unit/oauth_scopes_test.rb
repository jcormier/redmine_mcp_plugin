# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

class OauthScopesTest < ActiveSupport::TestCase
  def teardown
    Setting.clear_cache
  end

  def test_read_only_mode_requests_only_the_read_bootstrap
    configure('read_only' => '1')

    assert_equal RedmineMcp::OAUTH_BOOTSTRAP_SCOPES, RedmineMcp::OauthScopes.initial
  end

  # The default selection is what sign-in asked for before the setting
  # existed, so an upgrade changes nothing for existing OAuth applications.
  def test_write_mode_adds_the_default_selection
    configure('read_only' => '0')

    assert_equal(
      RedmineMcp::OAUTH_BOOTSTRAP_SCOPES +
        %w[add_issues edit_issues manage_issue_relations add_issue_watchers add_issue_notes manage_versions
           edit_wiki_pages log_time edit_own_time_entries manage_subtasks set_notes_private],
      RedmineMcp::OauthScopes.initial
    )
  end

  def test_read_only_mode_includes_private_note_reading
    configure('read_only' => '1')

    assert_includes RedmineMcp::OauthScopes.initial, 'view_private_notes'
    assert_not_includes RedmineMcp::OauthScopes.initial, 'set_notes_private'
  end

  def test_write_mode_keeps_admin_and_others_time_entries_out
    configure('read_only' => '0')

    scopes = RedmineMcp::OauthScopes.initial
    %w[admin edit_time_entries].each do |scope|
      assert_not_includes scopes, scope
    end
  end

  def test_every_initial_scope_is_a_declared_tier_scope
    configure('read_only' => '0')

    RedmineMcp::OauthScopes.initial.each do |scope|
      assert RedmineMcp::ScopeChallenge::SCOPE_TIERS.key?(scope.to_sym), "#{scope} has no declared tier"
    end
  end

  def test_settings_saved_before_the_selection_existed_get_the_default
    Setting.plugin_redmine_mcp = { 'enabled' => '1', 'read_only' => '0' }
    Setting.clear_cache

    assert_includes RedmineMcp::OauthScopes.initial, 'add_issues'
    assert_equal RedmineMcp::Settings::DEFAULTS['sign_in_write_scopes'], RedmineMcp::Settings.sign_in_write_scopes
  end

  def test_write_mode_requests_only_the_selected_scopes
    configure('read_only' => '0', 'sign_in_write_scopes' => ['', 'add_issues', 'set_issues_private', 'admin', 'bogus'])

    assert_equal RedmineMcp::OAUTH_BOOTSTRAP_SCOPES + %w[add_issues set_issues_private],
                 RedmineMcp::OauthScopes.initial
  end

  def test_an_empty_selection_requests_no_write_scope
    configure('read_only' => '0', 'sign_in_write_scopes' => [''])

    assert_equal RedmineMcp::OAUTH_BOOTSTRAP_SCOPES, RedmineMcp::OauthScopes.initial
  end

  def test_offered_scopes_cover_the_write_tools_and_leave_out_admin
    offered = RedmineMcp::OauthScopes.offered_write_scopes

    assert_empty RedmineMcp::Settings::DEFAULTS['sign_in_write_scopes'] - offered
    assert_includes offered, 'set_issues_private'
    assert_includes offered, 'set_own_issues_private'
    assert_empty offered & %w[admin edit_time_entries]
  end

  def test_obtainable_follows_the_token_and_the_selection
    configure('read_only' => '0', 'sign_in_write_scopes' => %w[add_issues])

    assert RedmineMcp::OauthScopes.obtainable?(nil, %i[log_time])
    assert RedmineMcp::OauthScopes.obtainable?(%w[view_issues], %i[add_issues])
    assert RedmineMcp::OauthScopes.obtainable?(%w[view_issues log_time], %i[log_time])
    assert RedmineMcp::OauthScopes.obtainable?(%w[admin], %i[log_time])
    assert_not RedmineMcp::OauthScopes.obtainable?(%w[view_issues], %i[log_time])
  end

  private

  def configure(overrides)
    Setting.plugin_redmine_mcp = RedmineMcp::Settings::DEFAULTS.merge('enabled' => '1').merge(overrides)
    Setting.clear_cache
  end
end
