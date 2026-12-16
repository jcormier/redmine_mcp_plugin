# frozen_string_literal: true

module RedmineMcp
  # Detects optional host plugins and keeps their data out of the MCP surface
  # when they are not installed. Detection is per call so a plugin loaded after
  # boot is picked up, and a missing constant never becomes a tool, schema
  # field, or payload key.
  module Integrations
    module_function

    # RedmineUP Checklists. Absent when the constant or the association is
    # missing, including a partial load.
    def checklists?
      return false unless Object.const_defined?(:Checklist)
      return false unless defined?(Issue)

      Issue.reflect_on_association(:checklists).present?
    rescue StandardError
      false
    end

    # Checklist journal details carry item text. Hide them from a caller who
    # may read the issue but not its checklists, and ignore the key entirely
    # when the plugin is not loaded.
    def hide_journal_detail?(issue, detail, user)
      return false unless detail.property == 'attr' && detail.prop_key == 'checklist'

      checklists? && !user.allowed_to?(:view_checklists, issue.project)
    end
  end
end
