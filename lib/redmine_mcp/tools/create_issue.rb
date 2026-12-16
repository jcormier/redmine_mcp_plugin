# frozen_string_literal: true

module RedmineMcp
  module Tools
    class CreateIssue < Base
      include IssueAttributes

      tool_name 'create_issue'
      title 'Create issue'
      description 'Create a new issue in a project.'
      permission :add_issues
      write true
      input_schema(
        'type' => 'object',
        'properties' => {
          'project' => { 'type' => %w[string integer],
                         'description' => 'Project identifier or numeric id.' },
          'subject' => { 'type' => 'string', 'description' => 'Issue subject.' },
          'description' => { 'type' => 'string',
                             'description' => 'Issue description. Written in the project\'s text formatting ' \
                                              '(text_formatting from get_project).' },
          'tracker' => { 'type' => 'string', 'description' => 'Tracker name. Defaults to the project default.' },
          'priority' => { 'type' => 'string', 'description' => 'Priority name. Defaults to the Redmine default.' },
          'status' => { 'type' => 'string',
                        'description' => 'Status name. Defaults to the tracker default. ' \
                                         'Must be allowed by the workflow for new issues.' },
          'assigned_to' => { 'type' => 'string', 'description' => 'Login or name of the user or group to assign to.' },
          'category' => { 'type' => 'string', 'description' => 'Issue category name in the project.' },
          'fixed_version' => { 'type' => 'string', 'description' => 'Target version name. Must be open.' },
          'parent_issue_id' => { 'type' => 'integer',
                                 'description' => 'Parent issue id. Requires the manage_subtasks permission.' },
          **SHARED_PROPERTIES,
          'watchers' => Watchers::SCHEMA,
          'uploads' => Uploads::SCHEMA
        },
        'required' => %w[project subject],
        'additionalProperties' => false
      )

      def self.required_permissions(arguments = {}, user: User.current)
        permissions = super
        permissions += %i[manage_subtasks] if arguments.key?('parent_issue_id')
        permissions += %i[add_issue_watchers] if arguments['watchers'].present?
        if arguments['is_private'] == true
          permissions += IssueAttributes.permissions_for_private_issue(user, find_project(user, arguments['project']))
        end
        permissions
      end

      private

      def perform(arguments)
        project = fetch_project(arguments['project'])
        authorize!(:add_issues, project)

        issue = Issue.new(project: project, author: user)
        # Core applies this default in IssuesController, not in the model.
        issue.start_date = user.today if Setting.default_issue_start_date_to_creation_date?
        attributes = { 'subject' => arguments['subject'].to_s,
                       'description' => arguments['description'].to_s }

        if (tracker_name = arguments['tracker'].presence)
          tracker = project.trackers.find_by(name: tracker_name.to_s)
          raise ToolError, "Project #{project.identifier} has no tracker named #{tracker_name.inspect}" if tracker.nil?

          attributes['tracker_id'] = tracker.id
        end

        if (priority_name = arguments['priority'].presence)
          priority = IssuePriority.active.find_by(name: priority_name.to_s)
          raise ToolError, "No active priority named #{priority_name.inspect}" if priority.nil?

          attributes['priority_id'] = priority.id
        end

        if (login = arguments['assigned_to'].presence)
          assignee = find_assignable(project, login.to_s)
          raise ToolError, "#{login.inspect} is not an assignable user or group on #{project.identifier}" if assignee.nil?

          attributes['assigned_to_id'] = assignee.id
        end

        if (status_name = arguments['status'].presence)
          attributes['status_id'] = status_id_for(issue, status_name)
        end

        if (category_name = arguments['category'].presence)
          attributes['category_id'] = category_id_for(issue, category_name)
        end

        # A blank name means no version here, as for the other optional names.
        version_arguments = arguments.slice('fixed_version', 'fixed_version_id').compact_blank
        attributes.merge!(version_attributes(issue, version_arguments))

        if (parent_id = arguments['parent_issue_id'].presence)
          attributes['parent_issue_id'] = parent_issue_id_for(issue, parent_id)
        end

        attributes.merge!(shared_attributes(arguments))
        issue.safe_attributes = attributes
        ensure_applied!(issue, attributes)
        if (names = arguments['watchers'].presence)
          authorize!(:add_issue_watchers, project)
          issue.safe_attributes = { 'watcher_user_ids' => Watchers.resolve(issue, user, names).map(&:id) }
        end
        apply_custom_fields!(issue, arguments['custom_fields'])
        attached = (uploads = arguments['uploads'].presence) ? Uploads.queue!(issue, user, uploads) : []
        raise ToolError, "Could not create issue: #{issue.errors.full_messages.join('; ')}" unless issue.save

        { id: issue.id, url: issue_url(issue), subject: issue.subject, project_identifier: project.identifier,
          status: issue.status&.name, tracker: issue.tracker&.name, category: issue.category&.name,
          fixed_version: issue.fixed_version&.name, parent_id: issue.parent_id,
          start_date: issue.start_date&.iso8601, due_date: issue.due_date&.iso8601,
          estimated_hours: issue.estimated_hours, is_private: issue.is_private?,
          watchers: issue.watcher_users.map { |watcher| identity(watcher) },
          custom_fields: visible_custom_fields(issue), created_on: iso(issue.created_on),
          attachments: Uploads.summarize(attached) }
      end
    end
  end
end
