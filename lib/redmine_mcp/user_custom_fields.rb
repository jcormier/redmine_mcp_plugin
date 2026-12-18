# frozen_string_literal: true

module RedmineMcp
  # User custom fields as list_users and whoami show and filter them. Core
  # shows a user custom field to everyone who can see the user when the field
  # is marked visible, and to administrators only otherwise; see
  # CustomFieldQueries for how a hidden field is treated.
  module UserCustomFields
    extend CustomFieldQueries

    def self.field_class = UserCustomField
    # Custom values name the base class of User.
    def self.customized_type = 'Principal'
    def self.table = 'users'
    def self.noun = 'user'

    FILTER_SCHEMA = filter_schema('Call list_users with include_custom_fields to see which fields there are.')
  end
end
