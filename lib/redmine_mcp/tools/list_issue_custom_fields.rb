# frozen_string_literal: true

module RedmineMcp
  module Tools
    class ListIssueCustomFields < Base
      include IssueAttributes

      tool_name 'list_issue_custom_fields'
      title 'List issue custom fields'
      description 'List the custom fields you can set on an issue, with their required flag and allowed ' \
                  'values. Pass project for a new issue, or issue_id for an existing one. Use the result ' \
                  'for the custom_fields of create_issue or update_issue.'
      permission :add_issues
      input_schema(
        'type' => 'object',
        'properties' => {
          'project' => { 'type' => %w[string integer],
                         'description' => 'Project identifier or numeric id, for a new issue.' },
          'issue_id' => { 'type' => 'integer', 'description' => 'Id of the existing issue to update.' },
          'tracker' => { 'type' => 'string',
                         'description' => 'Tracker name. Defaults to the first tracker you may create issues ' \
                                          'with, or to the current tracker of the issue.' }
        },
        'additionalProperties' => false
      )

      def self.required_permissions(arguments = {}, user: User.current)
        return super unless arguments.key?('issue_id')

        %i[edit_issues] + IssueAttributes.permissions_for_update(user, arguments['issue_id'], arguments.slice('tracker'))
      end

      # The declared permission covers new issues only; a caller who may just
      # edit issues needs the tool as well.
      def self.available_to?(user, oauth_scopes:)
        super || role_allows?(user, oauth_scopes: oauth_scopes, permissions: %i[edit_issues])
      end

      private

      def perform(arguments)
        if arguments.key?('project') == arguments.key?('issue_id')
          raise ToolError, 'Pass exactly one of project or issue_id'
        end

        issue = arguments.key?('issue_id') ? existing_issue(arguments) : new_issue(arguments)
        { issue_id: issue.id, project_identifier: issue.project.identifier, tracker: issue.tracker.name,
          custom_fields: IssueCustomFields.describe(issue, user) }.compact
      end

      def new_issue(arguments)
        project = fetch_project(arguments['project'])
        authorize!(:add_issues, project)
        tracker = IssueCustomFields.tracker_for_new_issue(project, arguments['tracker'], user)
        IssueCustomFields.new_issue(project, tracker, user)
      end

      # Never saved: changing the tracker only previews the fields it would offer.
      def existing_issue(arguments)
        issue = fetch_issue(arguments['issue_id'])
        authorize!(:edit_issues, issue.project)

        if arguments['tracker'].present?
          attributes = { 'tracker_id' => IssueCustomFields.tracker_for(issue.project, arguments['tracker']).id }
          issue.safe_attributes = attributes
          ensure_applied!(issue, attributes)
        end
        # After the tracker: edit permission can be limited to some trackers.
        raise ToolError, 'You do not have permission to do that' unless issue.attributes_editable?(user)

        issue
      end
    end
  end
end
