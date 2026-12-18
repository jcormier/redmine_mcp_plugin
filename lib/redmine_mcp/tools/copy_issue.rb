# frozen_string_literal: true

module RedmineMcp
  module Tools
    # Copies an issue the way core's "Copy" link does: Issue#copy_from carries
    # the fields, custom fields and watchers over, resets the status to the
    # tracker default, and after the save links the copy to its source and
    # copies the visible subtasks. Unlike core's form, attached files are
    # copied only on request.
    class CopyIssue < Base
      include IssueAttributes

      tool_name 'copy_issue'
      title 'Copy issue'
      description 'Copy an issue, into the same project or another one. The copy keeps the fields, custom ' \
                  'fields and watchers of the original, starts in the default status with you as its ' \
                  'author, and is linked to the original with a "copied to" relation. Attached files are ' \
                  'not copied unless copy_attachments is set. Change anything else on the copy with ' \
                  'update_issue.'
      permission :copy_issues
      write true
      input_schema(
        'type' => 'object',
        'properties' => {
          'id' => { 'type' => 'integer', 'description' => 'Issue to copy.' },
          'project' => { 'type' => %w[string integer],
                         'description' => 'Project the copy goes into (identifier or numeric id). Defaults ' \
                                          'to the project of the original.' },
          'subject' => { 'type' => 'string', 'description' => 'Subject of the copy. Defaults to the original\'s.' },
          'copy_attachments' => { 'type' => 'boolean',
                                  'description' => 'Also copy the attached files. Defaults to false.' },
          'copy_subtasks' => { 'type' => 'boolean',
                               'description' => 'Also copy the subtasks you can see, at every depth. ' \
                                                'Defaults to false.' },
          'link' => { 'type' => 'boolean',
                      'description' => 'Link the copy to the original. Defaults to true. Ignored where the ' \
                                       'administrator has fixed this either way.' }
        },
        'required' => %w[id],
        'additionalProperties' => false
      )

      def self.required_permissions(_arguments = {}, user: User.current)
        super + %i[add_issues]
      end

      private

      def perform(arguments)
        source = fetch_issue(arguments['id'])
        authorize!(:copy_issues, source.project)
        project = arguments['project'].present? ? fetch_project(arguments['project']) : source.project
        authorize!(:add_issues, project)

        copy = build_copy(source, project, arguments)
        cleared = clear_unusable!(copy)
        if arguments.key?('subject')
          subject = arguments['subject'].to_s.strip
          raise ToolError, 'subject must not be empty' if subject.empty?

          copy.subject = subject
        end
        raise ToolError, "Could not copy issue: #{copy.errors.full_messages.join('; ')}" unless copy.save

        result(source, copy.reload, cleared, arguments)
      end

      def build_copy(source, project, arguments)
        copy = Issue.new
        # Lets core journal the new relation on the original.
        copy.init_journal(user)
        copy.copy_from(source,
                       attachments: arguments['copy_attachments'] == true,
                       subtasks: arguments['copy_subtasks'] == true,
                       watchers: user.allowed_to?(:add_issue_watchers, project),
                       link: link?(arguments['link']))
        copy.author = user
        copy.project = project
        unless copy.allowed_target_trackers(user).include?(copy.tracker)
          raise ToolError, "You cannot create #{source.tracker&.name.inspect} issues in #{project.identifier}"
        end
        raise ToolError, 'Redmine has no default issue status for that tracker' if copy.status.nil?

        # Core keeps the parent; only for a caller who may set one.
        copy.parent_issue_id = source.parent_id if source.parent_id && user.allowed_to?(:manage_subtasks, project)
        copy
      end

      # Administration > Settings > Issue tracking > "Link issues on copy".
      def link?(argument)
        case Setting.link_copied_issue
        when 'yes' then true
        when 'no' then false
        else argument != false
        end
      end

      # Values a new issue may not have, which would fail the save: a version
      # that is not open, an assignee who is no longer active. Core drops the
      # same two when it copies subtasks.
      def clear_unusable!(copy)
        cleared = []
        if copy.fixed_version && !copy.assignable_versions.include?(copy.fixed_version)
          copy.fixed_version = nil
          cleared << 'fixed_version'
        end
        if copy.assigned_to && !copy.assignable_users.include?(copy.assigned_to)
          copy.assigned_to = nil
          cleared << 'assigned_to'
        end
        cleared
      end

      def result(source, copy, cleared, arguments)
        data = { id: copy.id, url: issue_url(copy), copied_from: source.id, subject: copy.subject,
                 project_identifier: copy.project.identifier, status: copy.status&.name,
                 tracker: copy.tracker&.name, assigned_to: identity(copy.assigned_to),
                 fixed_version: copy.fixed_version&.name, parent_id: copy.parent_id,
                 is_private: copy.is_private?, attachments_count: copy.attachments.count,
                 linked: IssueRelation.exists?(issue_from_id: source.id, issue_to_id: copy.id,
                                               relation_type: IssueRelation::TYPE_COPIED_TO),
                 created_on: iso(copy.created_on) }
        data[:not_copied] = cleared if cleared.any?
        if arguments['copy_subtasks'] == true
          # Core skips a subtask it cannot see or save and only logs it.
          data[:subtasks_copied] = copy.descendants.count
          data[:subtasks_of_original] = source.descendants.count
        end
        data
      end
    end
  end
end
