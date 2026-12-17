# frozen_string_literal: true

module RedmineMcp
  module Tools
    class UpdateIssue < Base
      include IssueAttributes

      tool_name 'update_issue'
      title 'Update issue'
      description 'Update a visible issue by id.'
      permission :edit_issues
      write true
      input_schema(
        'type' => 'object',
        'properties' => {
          'id' => { 'type' => 'integer', 'description' => 'Issue id.' },
          'subject' => { 'type' => 'string', 'description' => 'New issue subject.' },
          'description' => { 'type' => 'string', 'description' => 'New issue description, in the issue\'s text_formatting ' \
                                                                       '(see get_issue).' },
          'description_edits' => TextEdits::SCHEMA,
          'tracker' => { 'type' => 'string', 'description' => 'Tracker name.' },
          'priority' => { 'type' => 'string', 'description' => 'Priority name.' },
          'status' => { 'type' => 'string', 'description' => 'Target status name.' },
          'done_ratio' => { 'type' => 'integer', 'description' => 'Completion percentage from 0 to 100.' },
          'assigned_to' => { 'type' => 'string', 'description' => 'Login or name of the user or group to assign to, or "none" to unassign.' },
          'category' => { 'type' => 'string', 'description' => 'Issue category name, or "none" to clear.' },
          'fixed_version' => { 'type' => 'string',
                               'description' => 'Target version name, or "none" to clear. Must be open.' },
          'parent_issue_id' => { 'type' => %w[integer string],
                                 'description' => 'Parent issue id, or "none" to make it a top-level issue. ' \
                                                  'Requires the manage_subtasks permission.' },
          **SHARED_PROPERTIES,
          'notes' => { 'type' => 'string',
                       'description' => 'Optional comment to add with the update, in the issue\'s ' \
                                        'text_formatting (see get_issue). ' \
                                        'Requires the add_issue_notes permission.' },
          'private' => { 'type' => 'boolean', 'description' => 'Mark the note private when notes are provided.' },
          'uploads' => Uploads::SCHEMA
        },
        'required' => %w[id],
        'additionalProperties' => false
      )

      def self.required_permissions(arguments = {}, user: User.current)
        permissions = super
        permissions += %i[manage_subtasks] if arguments.key?('parent_issue_id')
        permissions += IssueAttributes.permissions_for_update(user, arguments['id'], arguments)
        permissions += %i[add_issue_notes] if arguments['notes'].present?
        permissions += %i[set_notes_private] if arguments['notes'].present? && arguments['private'] == true
        permissions
      end

      private

      def perform(arguments)
        issue = fetch_issue(arguments['id'])

        authorize!(:edit_issues, issue.project)

        attributes = {}

        if arguments.key?('subject')
          subject = arguments['subject'].to_s.strip
          raise ToolError, 'subject must not be empty' if subject.empty?

          attributes['subject'] = subject
        end

        if arguments.key?('description')
          raise ToolError, 'Give description or description_edits, not both' if arguments.key?('description_edits')

          attributes['description'] = arguments['description'].to_s
        elsif arguments.key?('description_edits')
          attributes['description'] =
            TextEdits.apply(issue.description, arguments['description_edits'], what: 'description')
        end

        if arguments.key?('tracker')
          tracker_name = arguments['tracker'].to_s
          tracker = issue.project.trackers.find_by(name: tracker_name)
          raise ToolError, "Project #{issue.project.identifier} has no tracker named #{tracker_name.inspect}" if tracker.nil?

          attributes['tracker_id'] = tracker.id
        end

        if arguments.key?('priority')
          priority_name = arguments['priority'].to_s
          priority = IssuePriority.active.find_by(name: priority_name)
          raise ToolError, "No active priority named #{priority_name.inspect}" if priority.nil?

          attributes['priority_id'] = priority.id
        end

        if arguments.key?('status')
          attributes['status_id'] = status_id_for(issue, arguments['status'])
        end

        if arguments.key?('done_ratio')
          done_ratio = arguments['done_ratio'].to_i
          raise ToolError, 'done_ratio must be between 0 and 100' unless (0..100).cover?(done_ratio)

          attributes['done_ratio'] = done_ratio
        end

        if arguments.key?('assigned_to')
          assigned_value = arguments['assigned_to'].to_s.strip
          raise ToolError, 'assigned_to must not be empty; pass "none" to unassign' if assigned_value.empty?

          if none?(assigned_value)
            # Not nil, which Redmine 6.1 takes for an absent assignee.
            attributes['assigned_to_id'] = ''
          else
            assignee = find_assignable(issue.project, assigned_value)
            raise ToolError, "#{assigned_value.inspect} is not an assignable user or group on #{issue.project.identifier}" if assignee.nil?

            attributes['assigned_to_id'] = assignee.id
          end
        end

        if arguments.key?('category')
          attributes['category_id'] = category_id_for(issue, arguments['category'])
        end

        attributes.merge!(version_attributes(issue, arguments))

        if arguments.key?('parent_issue_id')
          attributes['parent_issue_id'] = parent_issue_id_for(issue, arguments['parent_issue_id'])
        end

        attributes.merge!(shared_attributes(arguments))

        if arguments.key?('notes')
          notes = arguments['notes'].to_s
          raise ToolError, 'notes must not be empty' if notes.strip.empty?

          issue.init_journal(user, notes)

          if arguments['private']
            authorize!(:set_notes_private, issue.project)
            issue.private_notes = true
          end
        end

        # Core records history (changed attributes, added files) only through the
        # current journal, so an update without notes still needs one, as
        # IssuesController always opens it. It must exist before the attributes
        # change, because it snapshots them; an empty journal is not saved.
        issue.init_journal(user) unless issue.current_journal

        unless attributes.empty?
          issue.safe_attributes = attributes
          ensure_applied!(issue, attributes)
        end
        # After the attributes: the note and attachment permissions can depend on
        # the tracker, and core checks them against the one the update sets.
        authorize_note!(issue) if arguments.key?('notes')
        apply_custom_fields!(issue, arguments['custom_fields'])
        attached = (uploads = arguments['uploads'].presence) ? queue_uploads!(issue, uploads) : []
        raise ToolError, "Could not update issue: #{issue.errors.full_messages.join('; ')}" unless issue.save

        {
          id: issue.id,
          url: issue_url(issue),
          subject: issue.subject,
          project_identifier: issue.project.identifier,
          status: issue.status&.name,
          tracker: issue.tracker&.name,
          priority: issue.priority&.name,
          assigned_to_id: issue.assigned_to_id,
          category: issue.category&.name,
          fixed_version: issue.fixed_version&.name,
          parent_id: issue.parent_id,
          done_ratio: issue.done_ratio,
          start_date: issue.start_date&.iso8601,
          due_date: issue.due_date&.iso8601,
          estimated_hours: issue.estimated_hours,
          is_private: issue.is_private?,
          custom_fields: visible_custom_fields(issue),
          updated_on: iso(issue.updated_on),
          attachments: Uploads.summarize(attached)
        }
      end
    end
  end
end
