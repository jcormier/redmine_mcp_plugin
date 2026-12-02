# frozen_string_literal: true

module RedmineMcp
  # Which details of another user a tool may return.
  #
  # Core Redmine shows a login to anyone who can see the user. Sites that hide
  # logins do it with the redmine_plugin_user_visibility plugin
  # (https://github.com/CriticalLink/redmine_plugin_user_visibility), which
  # limits them to admins, the user themselves and a staff group. When that
  # plugin is installed its rule is applied here too, so MCP does not hand out
  # what the web UI and REST API withhold.
  module UserDetails
    def self.login_visible?(target, viewer)
      rule = policy
      rule.nil? || rule.details_visible?(target, viewer)
    end

    # The installed visibility plugin, or nil when there is none.
    def self.policy
      return nil unless defined?(::RedminePluginUserVisibility)

      ::RedminePluginUserVisibility.respond_to?(:details_visible?) ? ::RedminePluginUserVisibility : nil
    end
  end
end
