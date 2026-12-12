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
    # Input properties create_issue and update_issue have in common.
    SHARED_PROPERTIES = {
      'fixed_version_id' => { 'type' => 'integer',
                              'description' => 'Target version id, instead of fixed_version, for a name that ' \
                                               'several projects share. See list_versions.' },
      'start_date' => { 'type' => 'string',
                        'description' => 'Start date as YYYY-MM-DD. On update, "none" clears it.' },
      'due_date' => { 'type' => 'string',
                      'description' => 'Due date as YYYY-MM-DD. On update, "none" clears it.' },
      'estimated_hours' => { 'type' => %w[number string], 'minimum' => 0,
                             'description' => 'Estimated hours as a number. On update, "none" clears it.' },
      'is_private' => { 'type' => 'boolean',
                        'description' => 'Whether the issue is private. Requires the set_issues_private ' \
                                         'permission, or set_own_issues_private on your own issues.' },
      'custom_fields' => {
        'type' => 'array',
        'description' => 'Custom field values, each naming the field by id or name. Use ' \
                         'list_issue_custom_fields to see the fields, required flags and allowed values.',
        'items' => {
          'type' => 'object',
          'properties' => {
            'id' => { 'type' => 'integer', 'description' => 'Custom field id.' },
            'name' => { 'type' => 'string', 'description' => 'Custom field name.' },
            'value' => { 'type' => %w[string array], 'items' => { 'type' => 'string' },
                         'description' => 'The value, or the label of an allowed value. ' \
                                          'An array for multi-value fields. An empty string clears the field.' }
          },
          'required' => %w[value],
          'additionalProperties' => false
        }
      }
    }.freeze

    PRIVACY_PERMISSIONS = %i[set_issues_private set_own_issues_private].freeze

    # Argument-dependent permissions to demand before the tool body runs, so an
    # OAuth client gets a step-up challenge instead of a tool error it cannot act
    # on. Core's safe_attributes= still decides when the values are set.
    #
    # They run on raw arguments, before schema validation. Nothing is demanded
    # for a project or issue the caller cannot read, where the tool body refuses:
    # a challenge would reveal who wrote the issue and whether it is private.
    class << self
      def permissions_for_private_issue(user, project)
        project ? challengeable(user, project, PRIVACY_PERMISSIONS) : []
      end

      def permissions_for_update(user, issue_id, arguments)
        return [] unless arguments.key?('is_private') || arguments['tracker'].present?

        issue = Issue.visible(user).find_by(id: issue_id.to_s.to_i)
        return [] unless issue&.visible?(user)

        permissions = []
        if (tracker = new_tracker(issue, arguments['tracker']))
          # Core offers another tracker only to those who may add issues to it.
          permissions += challengeable(user, issue.project, %i[add_issues], tracker: tracker)
        end
        if arguments.key?('is_private') && issue.is_private? != arguments['is_private']
          candidates = issue.author_id == user.id ? PRIVACY_PERMISSIONS : PRIVACY_PERMISSIONS.first(1)
          permissions += challengeable(user, issue.project, candidates)
        end
        permissions
      end

      private

      # The tracker the update would change to, or nil when it changes none.
      def new_tracker(issue, name)
        return if name.blank?

        tracker = issue.project.trackers.find_by(name: name.to_s)
        tracker unless tracker&.id == issue.tracker_id
      end

      # One of +candidates+, any of which is enough: preferably one the token
      # holds, else one the user's roles in this project grant. Empty when they
      # grant none, because no scope would help then, wherever else the user may
      # hold the permission. An administrator is the exception: the admin scope
      # helps, and the controller asks for it when no role grants the permission.
      # Pass +tracker+ for a permission that roles can limit to some trackers.
      def challengeable(user, project, candidates, tracker: nil)
        permission = candidates.find { |candidate| user.allowed_to?(candidate, project) }
        permission ||= candidates.find do |candidate|
          user.roles_for_project(project).any? do |role|
            tracker ? role.permissions_tracker?(candidate, tracker) : role.allowed_to?(candidate)
          end
        end
        # Not admin?, which is false without the admin scope.
        permission ||= candidates.first if user[:admin]
        [permission].compact
      end
    end

    private

    # Attributes for the dates, estimate, and privacy arguments that are present.
    def shared_attributes(arguments)
      attributes = {}
      %w[start_date due_date].each do |field|
        attributes[field] = date_for(field, arguments[field]) if arguments.key?(field)
      end
      attributes['estimated_hours'] = hours_for(arguments['estimated_hours']) if arguments.key?('estimated_hours')
      attributes['is_private'] = arguments['is_private'] if arguments.key?('is_private')
      attributes
    end

    def date_for(field, value)
      none?(value) ? nil : Date.iso8601(value.to_s).iso8601
    rescue ArgumentError
      raise ToolError, "#{field} must be a date as YYYY-MM-DD or \"none\", got #{value.inspect}"
    end

    def hours_for(value)
      return nil if none?(value)
      return value if value.is_a?(Numeric)

      raise ToolError, "estimated_hours must be a number or \"none\", got #{value.inspect}"
    end

    # Apply after the other attributes: the settable fields depend on the tracker
    # and status. Checked explicitly because IssueCustomFields.resolve knows
    # which fields are editable but not whether the issue is.
    def apply_custom_fields!(issue, entries)
      return if entries.blank?
      raise ToolError, 'Not allowed to set custom_fields on this issue' unless issue.safe_attribute?('custom_field_values', user)

      issue.safe_attributes = { 'custom_field_values' => IssueCustomFields.resolve(issue, user, entries) }
    end

    def visible_custom_fields(issue)
      issue.visible_custom_field_values(user).map do |value|
        { id: value.custom_field_id, name: value.custom_field.name, value: value.value }
      end
    end

    def none?(value)
      value.to_s.strip.casecmp('none').zero?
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
    # the issue form offers. Version names are unique within a project only, so
    # sharing can offer several of the same name.
    def fixed_version_id_for(issue, name)
      return nil if none?(name)

      versions = issue.assignable_versions.select { |candidate| candidate.name == name.to_s }
      if versions.empty?
        raise ToolError, "No open version named #{name.to_s.inspect} is available in #{issue.project.identifier}"
      end
      if versions.many?
        raise ToolError, "#{issue.project.identifier} has more than one version named #{name.to_s.inspect}; " \
                         "pass fixed_version_id instead, one of #{versions.map(&:id).sort.join(', ')}"
      end

      versions.first.id
    end

    # The fixed_version_id attribute for whichever version argument is present.
    def version_attributes(issue, arguments)
      if arguments.key?('fixed_version_id')
        raise ToolError, 'Pass either fixed_version or fixed_version_id' if arguments.key?('fixed_version')

        id = arguments['fixed_version_id']
        unless issue.assignable_versions.any? { |candidate| candidate.id == id }
          raise ToolError, "No open version with id #{id.inspect} is available in #{issue.project.identifier}"
        end

        { 'fixed_version_id' => id }
      elsif arguments.key?('fixed_version')
        { 'fixed_version_id' => fixed_version_id_for(issue, arguments['fixed_version']) }
      else
        {}
      end
    end

    # parent_issue_id is a safe attribute only with :manage_subtasks. Checked
    # up front so a caller without it is told, not ignored. The parent goes
    # through fetch_issue like every other issue lookup; core then validates
    # cross-project subtask settings and cycles on save.
    def parent_issue_id_for(issue, value)
      authorize!(:manage_subtasks, issue.project)
      return nil if none?(value)

      # "#5" as well as 5, like the parent field in the issue form.
      fetch_issue(value.is_a?(String) ? value.delete_prefix('#') : value).id
    end

    # safe_attributes= filters by permission, tracker and workflow -- read-only
    # fields, disallowed status transitions, values derived from subtasks -- and
    # drops what it filters silently. Without this check a value that did not
    # stick comes back as success, which is the
    # plausible-answer-to-another-question failure SchemaValidator exists to
    # prevent. Compares values rather than asking safe_attribute?, so repeating
    # the current value of a read-only field is not an error.
    def ensure_applied!(issue, attributes)
      ignored = attributes.reject { |name, value| applied?(issue, name, value) }.keys
      return if ignored.empty?

      names = ignored.map { |name| name == 'parent_issue_id' ? name : name.delete_suffix('_id') }
      raise ToolError, "Not allowed to set #{names.join(', ')} on this issue"
    end

    def applied?(issue, name, value)
      current = issue.public_send(name)
      # Core stores CRLF line breaks, and leaves an empty text nil when the
      # tracker disables the field.
      return current.to_s.gsub(/\r\n?/, "\n") == value.to_s.gsub(/\r\n?/, "\n") if %w[subject description].include?(name)

      current == Issue.type_for_attribute(name).cast(value)
    end
  end
end
