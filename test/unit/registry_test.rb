# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# Registry.register is how other plugins expose tools. Anything it accepts runs
# through ScopeChallenge, which fails closed on undeclared or cross-tier
# permissions, so the checks here stop a bad registration from breaking every
# OAuth sign-in.
class RedmineMcpRegistryTest < ActiveSupport::TestCase
  fixtures :projects, :users, :roles, :members, :member_roles, :enabled_modules

  def setup
    @saved_tools = RedmineMcp::Registry.send(:external_tools).dup
    @saved_sources = RedmineMcp::Registry.send(:sources).dup
  end

  def teardown
    RedmineMcp::Registry.instance_variable_set(:@external_tools, @saved_tools)
    RedmineMcp::Registry.instance_variable_set(:@sources, @saved_sources)
  end

  def test_registered_tool_is_appended_after_the_built_in_tools
    tool = tool_class('external_read', permission: :view_issues)
    RedmineMcp::Registry.register(tool, plugin: :other_plugin)

    assert_equal tool, RedmineMcp::Registry.all.last
    assert_equal RedmineMcp::Registry.built_in + RedmineMcp::Registry.optional, RedmineMcp::Registry.all[0...-1]
    assert_equal 'other_plugin', RedmineMcp::Registry.source_of(tool)
    assert_nil RedmineMcp::Registry.source_of(RedmineMcp::Tools::WhoAmI)
  end

  def test_nothing_is_registered_by_default
    assert_empty RedmineMcp::Registry.external
    assert_equal RedmineMcp::Registry.built_in + RedmineMcp::Registry.optional, RedmineMcp::Registry.all
  end

  def test_registering_the_same_name_again_replaces_the_tool
    first = tool_class('external_read')
    second = tool_class('external_read')
    RedmineMcp::Registry.register(first)
    RedmineMcp::Registry.register(second)

    assert_equal [second], RedmineMcp::Registry.external
  end

  def test_refuses_a_class_outside_tools_base
    assert_raises(ArgumentError) { RedmineMcp::Registry.register(Class.new(MCP::Tool)) }
    assert_raises(ArgumentError) { RedmineMcp::Registry.register(Object) }
  end

  def test_refuses_a_built_in_tool_name
    assert_raises(ArgumentError) { RedmineMcp::Registry.register(tool_class('get_issue')) }
    assert_empty RedmineMcp::Registry.external
  end

  def test_refuses_a_permission_without_a_scope_tier
    assert_raises(ArgumentError) do
      RedmineMcp::Registry.register(tool_class('external_read', permission: :manage_members))
    end
  end

  def test_refuses_a_permission_in_the_wrong_tier
    assert_raises(ArgumentError) do
      RedmineMcp::Registry.register(tool_class('external_read', permission: :log_time))
    end
    assert_raises(ArgumentError) do
      RedmineMcp::Registry.register(tool_class('external_write', permission: :view_issues, write: true))
    end
  end

  # A registration must never change what clients ask for at sign-in: an OAuth
  # application that does not allow the new scope would refuse every sign-in.
  def test_registered_write_tool_is_offered_as_a_sign_in_scope_only
    Setting.plugin_redmine_mcp = RedmineMcp::Settings::DEFAULTS.merge(
      'enabled' => '1', 'read_only' => '0', 'sign_in_write_scopes' => %w[add_issues]
    )

    RedmineMcp::Registry.register(tool_class('external_write', permission: :set_issues_private, write: true))

    assert_includes RedmineMcp::OauthScopes.offered_write_scopes, 'set_issues_private'
    assert_equal RedmineMcp::OAUTH_BOOTSTRAP_SCOPES + %w[add_issues], RedmineMcp::OauthScopes.initial
  ensure
    Setting.clear_cache
  end

  def test_registered_tool_is_listed_and_callable_like_a_built_in_one
    tool = tool_class('external_read', permission: :view_issues)
    RedmineMcp::Registry.register(tool, plugin: :other_plugin)

    assert tool.available_to?(User.find(2), oauth_scopes: nil)
    assert_equal 'external_read', tool.to_h[:name]
  end

  private

  def tool_class(name, permission: nil, write: false)
    required = permission
    mutating = write
    Class.new(RedmineMcp::Tools::Base) do
      tool_name name
      description 'Test tool'
      self.permission(required) if required
      self.write(true) if mutating
    end
  end
end
