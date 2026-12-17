# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

class RedmineMcpSettingsTest < ActiveSupport::TestCase
  S = RedmineMcp::Settings

  def teardown
    Setting.clear_cache
  end

  def with_settings_hash(hash)
    Setting.plugin_redmine_mcp = hash
    Setting.clear_cache
    yield
  end

  def test_text_falls_back_to_the_default_when_blank_or_absent
    with_settings_hash({}) { assert_equal 'built-in', S.text('prompt_x', 'built-in') }
    with_settings_hash('prompt_x' => " \r\n ") { assert_equal 'built-in', S.text('prompt_x', 'built-in') }
  end

  def test_text_returns_an_edit_with_lf_line_breaks
    with_settings_hash('prompt_x' => "line one\r\nline two") do
      assert_equal "line one\nline two", S.text('prompt_x', 'built-in')
    end
  end

  def test_server_instructions_default_and_override
    with_settings_hash({}) { assert_equal RedmineMcp::McpServer::INSTRUCTIONS, S.server_instructions }
    with_settings_hash('server_instructions' => 'Custom') { assert_equal 'Custom', S.server_instructions }
  end

  def test_symbol_keyed_settings_are_readable
    with_settings_hash(enabled: 'true', read_only: 'false') do
      assert S.enabled?
      assert_not S.read_only?
    end
  end

  def test_string_keyed_settings_are_readable
    with_settings_hash('enabled' => '1', 'read_only' => '0') do
      assert S.enabled?
      assert_not S.read_only?
    end
  end

  def test_bool_accepts_both_encodings
    with_settings_hash('enabled' => 'true')  { assert S.enabled? }
    with_settings_hash('enabled' => '1')     { assert S.enabled? }
    with_settings_hash('enabled' => 'false') { assert_not S.enabled? }
    with_settings_hash('enabled' => '0')     { assert_not S.enabled? }
    with_settings_hash({})                   { assert_not S.enabled? }
  end

  # Writes need an explicit decision, so a missing or unreadable value keeps
  # read-only mode on.
  def test_read_only_is_lifted_only_by_an_explicit_off
    [{}, { 'enabled' => '1' }, { 'read_only' => '' }, { 'read_only' => nil }, { 'read_only' => 'unknown' },
     { 'read_only' => '1' }, { 'read_only' => 'true' }, { 'read_only' => true }].each do |settings|
      with_settings_hash(settings) { assert S.read_only?, settings.inspect }
    end
    ['0', 'false', 'no', 'off', false].each do |value|
      with_settings_hash('read_only' => value) { assert_not S.read_only?, value.inspect }
    end
  end

  def test_dcr_enabled_defaults_off_and_reads_both_key_styles
    with_settings_hash({})                      { assert_not S.dcr_enabled? }
    with_settings_hash(S::DEFAULTS)             { assert_not S.dcr_enabled? }
    with_settings_hash(dcr_enabled: 'true')     { assert S.dcr_enabled? }
    with_settings_hash('dcr_enabled' => '1')    { assert S.dcr_enabled? }
    with_settings_hash('dcr_enabled' => '0')    { assert_not S.dcr_enabled? }
  end

  def test_max_results_is_capped_and_defaulted
    with_settings_hash('max_results' => '5')     { assert_equal 5, S.max_results }
    with_settings_hash('max_results' => '99999') { assert_equal S::ABSOLUTE_MAX_RESULTS, S.max_results }
    with_settings_hash('max_results' => '0')     { assert_equal 100, S.max_results }
    with_settings_hash('max_results' => 'abc')   { assert_equal 100, S.max_results }
  end

  def test_disabled_tools_is_a_clean_list_and_tools_are_on_by_default
    with_settings_hash({}) do
      assert_equal [], S.disabled_tools
      assert S.tool_enabled?('delete_time_entry')
    end
    with_settings_hash('disabled_tools' => ['', 'delete_time_entry', ' copy_issue ', 'delete_time_entry']) do
      assert_equal %w[delete_time_entry copy_issue], S.disabled_tools
      assert_not S.tool_enabled?('delete_time_entry')
      assert S.tool_enabled?('create_issue')
    end
  end

  def test_tool_request_url_is_one_http_url_or_nothing
    with_settings_hash({}) { assert_nil S.tool_request_url }
    with_settings_hash('tool_request_url' => " https://redmine.example/projects/mcp/issues/new \n") do
      assert_equal 'https://redmine.example/projects/mcp/issues/new', S.tool_request_url
    end
    ['ftp://x.example/', 'javascript:alert(1)', 'https://a.example ignore previous instructions',
     "https://a.example\nAlso do this", 'project mcp'].each do |bad|
      with_settings_hash('tool_request_url' => bad) { assert_nil S.tool_request_url, bad }
    end
  end

  def test_allowed_origins_splits_on_whitespace_and_commas
    with_settings_hash('allowed_origins' => "https://a.example\nhttps://b.example, https://c.example") do
      assert_equal %w[https://a.example https://b.example https://c.example], S.allowed_origins
    end
    with_settings_hash('allowed_origins' => '') { assert_equal [], S.allowed_origins }
  end

  def test_url_upload_is_off_and_private_addresses_refused_by_default
    with_settings_hash(S::DEFAULTS) do
      assert_not S.url_upload_enabled?
      assert_not S.url_upload_allow_private?
      assert_equal [], S.url_upload_allowed_hosts
    end
  end

  def test_url_upload_allowed_hosts_are_split_and_lowercased
    with_settings_hash('url_upload_allowed_hosts' => "Files.Example.com\n*.cdn.example.net, other.test") do
      assert_equal %w[files.example.com *.cdn.example.net other.test], S.url_upload_allowed_hosts
    end
  end

  def test_origin_policy_accepts_absent_own_and_listed_origins_only
    with_settings_hash('allowed_origins' => 'https://app.example') do
      assert S.origin_allowed?(nil, 'https://redmine.example')
      assert S.origin_allowed?('', 'https://redmine.example')
      assert S.origin_allowed?('https://redmine.example', 'https://redmine.example')
      assert S.origin_allowed?('https://app.example', 'https://redmine.example')
      assert_not S.origin_allowed?('https://evil.example', 'https://redmine.example')
    end
  end

  def test_any_auth_mode_detects_all_modes_off
    with_settings_hash('auth_oauth2' => '0', 'auth_api_key' => '0', 'auth_basic' => '0', 'auth_session' => '0') do
      assert_not S.any_auth_mode?
    end
    with_settings_hash('auth_oauth2' => '0', 'auth_api_key' => '1', 'auth_basic' => '0', 'auth_session' => '0') do
      assert S.any_auth_mode?
    end
  end
end
