# frozen_string_literal: true

module RedmineMcp
  module Tools
    class AddIssueWatcher < Base
      tool_name 'add_issue_watcher'
      title 'Add issue watcher'
      description 'Add a user or group as a watcher of an issue, so they are notified of its updates.'
      permission :add_issue_watchers
      write true
      input_schema(
        'type' => 'object',
        'properties' => {
          'id' => { 'type' => 'integer', 'description' => 'Issue id.' },
          'user' => { 'type' => 'string',
                      'description' => 'Login or full name of the user or group to add, or "me".' }
        },
        'required' => %w[id user],
        'additionalProperties' => false
      )

      private

      def perform(arguments)
        issue = Issue.visible(user).find_by(id: arguments['id'].to_i)
        raise ToolError, "No visible issue with id #{arguments['id'].inspect}" if issue.nil?

        authorize!(:add_issue_watchers, issue.project)

        principal = Watchers.find(issue, user, arguments['user'])
        already = issue.watched_by?(principal)
        unless already
          watcher = Watcher.new(watchable: issue, user: principal)
          raise ToolError, "Could not add watcher: #{watcher.errors.full_messages.join('; ')}" unless watcher.save
        end

        { issue_id: issue.id, watcher: identity(principal), already_watching: already }
      end
    end
  end
end
