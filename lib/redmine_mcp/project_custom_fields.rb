# frozen_string_literal: true

module RedmineMcp
  # Project custom fields as list_projects and get_project show and filter
  # them. See CustomFieldQueries for the visibility rule.
  module ProjectCustomFields
    extend CustomFieldQueries

    def self.field_class = ProjectCustomField
    def self.customized_type = 'Project'
    def self.table = 'projects'
    def self.noun = 'project'

    FILTER_SCHEMA = filter_schema("get_project shows a project's custom fields.")
  end
end
