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

    # Custom fields of a user are details in the same sense: where the plugin
    # hides a login, MCP hides that user's custom field values too, though the
    # plugin itself leaves them on the profile page.
    def self.custom_fields_visible?(target, viewer)
      login_visible?(target, viewer)
    end

    # Whether +viewer+ may see every user's details, and so may search on them.
    def self.sees_everyones?(viewer)
      rule = policy
      return true if rule.nil?

      rule.respond_to?(:sees_all_details?) ? rule.sees_all_details?(viewer) : viewer.admin?
    end

    # The installed visibility plugin, or nil when there is none.
    def self.policy
      return nil unless defined?(::RedminePluginUserVisibility)

      ::RedminePluginUserVisibility.respond_to?(:details_visible?) ? ::RedminePluginUserVisibility : nil
    end
  end
end
