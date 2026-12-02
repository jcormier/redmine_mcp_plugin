# frozen_string_literal: true

module RedmineMcp
  # Name-to-id resolution shared by create_issue and update_issue, for the
  # fields a caller names rather than numbers.
  #
  # The resolvers take the issue, not just its project, because what is
  # assignable depends on it: versions on the project and its sharing settings,
  # statuses on the workflow.
  #
  # "none" clears an optional field, the convention assigned_to already uses.
  module IssueAttributes
    # Fields safe_attributes= may drop without a word. See ensure_applied!.
    CHECKED_ATTRIBUTES = %w[status_id category_id fixed_version_id parent_issue_id
                            start_date due_date estimated_hours is_private].freeze

    DATE_FIELDS = %w[start_date due_date].freeze

    # Input schema for the planning fields create_issue and update_issue share.
    # The dates carry no JSON Schema "format": update_issue also takes "none".
    def self.planning_schema(clearable:)
      clear = clearable ? ', or "none" to clear' : ''
      {
        'start_date' => { 'type' => 'string', 'description' => "Start date, ISO-8601 (YYYY-MM-DD)#{clear}." },
        'due_date' => { 'type' => 'string', 'description' => "Due date, ISO-8601 (YYYY-MM-DD)#{clear}." },
        'estimated_hours' => { 'type' => clearable ? %w[number string] : 'number',
                               'description' => "Estimated time in hours, e.g. 1.5#{clear}." },
        'is_private' => { 'type' => 'boolean',
                          'description' => 'Make the issue private. Requires set_issues_private, or ' \
                                           'set_own_issues_private on an issue the caller created.' }
      }
    end

    # The permission the private flag needs for +user+: the wider one when any
    # of the user's roles grants it, otherwise the author-only one. Looked up
    # on roles, not allowed_to?, so OAuth scope narrowing does not change which
    # scope a challenge asks for.
    def self.private_flag_permission(user)
      roles = user.roles.to_a | [user.builtin_role]
      roles.any? { |role| role.allowed_to?(:set_issues_private) } ? :set_issues_private : :set_own_issues_private
    end

    private

    def none?(value)
      value.to_s.strip.casecmp('none').zero?
    end

    # Adds start_date, due_date, estimated_hours and is_private to +attributes+
    # for the ones the caller sent. A blank or "none" value clears the field.
    def planning_attributes!(attributes, arguments)
      DATE_FIELDS.each do |field|
        next unless arguments.key?(field)

        attributes[field] = date_for(field, arguments[field])
      end

      if arguments.key?('estimated_hours')
        attributes['estimated_hours'] = estimated_hours_for(arguments['estimated_hours'])
      end

      attributes['is_private'] = arguments['is_private'] == true if arguments.key?('is_private')
    end

    def date_for(field, value)
      text = value.to_s.strip
      return nil if text.empty? || none?(text)

      Date.iso8601(text).iso8601
    rescue ArgumentError
      raise ToolError, "#{field} must be an ISO-8601 date (YYYY-MM-DD)"
    end

    def estimated_hours_for(value)
      return nil if value.nil? || value.to_s.strip.empty? || none?(value)

      hours = Float(value, exception: false)
      raise ToolError, 'estimated_hours must be a number of hours or "none"' if hours.nil?
      raise ToolError, 'estimated_hours must not be negative' if hours.negative?

      hours
    end

    def status_id_for(issue, name)
      status = IssueStatus.find_by(name: name.to_s)
      raise ToolError, "Project #{issue.project.identifier} has no status named #{name.to_s.inspect}" if status.nil?

      status.id
    end

    def category_id_for(issue, name)
      return nil if none?(name)

      category = issue.project.issue_categories.find_by(name: name.to_s)
      raise ToolError, "Project #{issue.project.identifier} has no category named #{name.to_s.inspect}" if category.nil?

      category.id
    end

    # assignable_versions rather than project.versions: it applies version
    # sharing and leaves out closed and locked versions, which is exactly what
    # the issue form offers.
    def fixed_version_id_for(issue, name)
      return nil if none?(name)

      version = issue.assignable_versions.detect { |candidate| candidate.name == name.to_s }
      if version.nil?
        raise ToolError, "No open version named #{name.to_s.inspect} is available in #{issue.project.identifier}"
      end

      version.id
    end

    # parent_issue_id is a safe attribute only with :manage_subtasks. Checked
    # up front so a caller without it is told, not ignored. The parent goes
    # through Issue.visible like every other issue lookup; core then validates
    # cross-project subtask settings and cycles on save.
    def parent_issue_id_for(issue, value)
      authorize!(:manage_subtasks, issue.project)
      return nil if none?(value)

      # "#5" as well as 5, like the parent field in the issue form.
      parent = Issue.visible(user).find_by(id: value.to_s.delete_prefix('#').to_i)
      raise ToolError, "No visible issue with id #{value.inspect}" if parent.nil?

      parent.id
    end

    # safe_attributes= filters by permission and by workflow -- read-only
    # fields, disallowed status transitions -- and drops what it filters
    # silently. Without this check a status that did not stick comes back as
    # success, which is the plausible-answer-to-another-question failure
    # SchemaValidator exists to prevent.
    def ensure_applied!(issue, attributes)
      ignored = attributes.slice(*CHECKED_ATTRIBUTES).reject { |key, value| applied?(issue, key, value) }.keys
      return if ignored.empty?

      raise ToolError, "Not allowed to set #{ignored.join(', ')} on this issue"
    end

    def applied?(issue, key, value)
      current = issue.public_send(key)
      case key
      when *DATE_FIELDS then current&.iso8601 == value
      when 'estimated_hours' then current&.to_f == value&.to_f
      when 'is_private' then (current == true) == value
      else current == value
      end
    end
  end
end
