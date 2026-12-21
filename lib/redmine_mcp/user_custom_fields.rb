# frozen_string_literal: true

module RedmineMcp
  # User custom fields as list_users and whoami show and filter them. Core
  # shows a user custom field to everyone who can see the user when the field
  # is marked visible, and to administrators only otherwise; see
  # CustomFieldQueries for how a hidden field is treated.
  #
  # On top of that, where redmine_plugin_user_visibility is installed, another
  # user's values go only to the viewers that plugin shows logins to
  # (UserDetails). Everyone else gets their own values and nothing else.
  module UserCustomFields
    extend CustomFieldQueries

    # nil, not [], for a user whose values are withheld: the caller can tell
    # "not shown to you" from "has no custom fields".
    def self.values(record, user)
      super if UserDetails.custom_fields_visible?(record, user)
    end

    # A filter must not reveal a value the caller could not read, so a caller
    # who sees only their own values can match only themselves.
    def self.filter(scope, entries, user)
      narrowed = super
      return narrowed if Array(entries).empty? || UserDetails.sees_everyones?(user)

      narrowed.where(users: { id: user.id })
    end

    def self.field_class = UserCustomField
    # Custom values name the base class of User.
    def self.customized_type = 'Principal'
    def self.table = 'users'
    def self.noun = 'user'

    FILTER_SCHEMA = filter_schema('Call list_users with include_custom_fields to see which fields there are. ' \
                                  'Where this Redmine hides other users\' details from you, only you can match.')
  end
end
