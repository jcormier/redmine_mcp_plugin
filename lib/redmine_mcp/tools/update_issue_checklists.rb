# frozen_string_literal: true

module RedmineMcp
  module Tools
    # Offered only while the RedmineUP Checklists plugin is loaded; see
    # Registry.optional.
    class UpdateIssueChecklists < Base
      tool_name 'update_issue_checklists'
      title 'Update issue checklists'
      description 'Add, update, reorder, complete, or remove checklist items on an issue. ' \
                  'Items without id are added, items with id are updated, and _destroy removes one. ' \
                  'subject is required for every item, including updates and removals. ' \
                  'get_issue returns the current items with their ids.'
      permission :edit_checklists
      write true
      destructive true
      input_schema(
        'type' => 'object',
        'properties' => {
          'id' => { 'type' => 'integer', 'description' => 'Issue id.' },
          'checklists' => {
            'type' => 'array',
            'description' => 'Checklist items to add, change or remove. Items not listed are left as they are.',
            'items' => {
              'type' => 'object',
              'properties' => {
                'id' => { 'type' => 'integer', 'description' => 'Existing item id. Omit to add.' },
                'subject' => { 'type' => 'string',
                               'description' => 'Item text. Required, including when updating or removing.' },
                'is_done' => { 'type' => 'boolean', 'description' => 'Whether the item is done.' },
                'is_section' => { 'type' => 'boolean', 'description' => 'Whether the item is a section header.' },
                'position' => { 'type' => 'integer', 'minimum' => 1,
                                'description' => '1-based position. Defaults to the end.' },
                '_destroy' => { 'type' => 'boolean', 'description' => 'Remove the item with this id.' }
              },
              'required' => %w[subject],
              'additionalProperties' => false
            }
          }
        },
        'required' => %w[id checklists],
        'additionalProperties' => false
      )

      private

      def perform(arguments)
        raise ToolError, 'Checklists are not available on this Redmine' unless Integrations.checklists?

        issue = fetch_issue(arguments['id'])
        authorize!(:edit_checklists, issue.project)
        Integrations::Checklists.apply!(issue, arguments['checklists'], user)
        { issue_id: issue.id, url: issue_url(issue), checklists: Integrations::Checklists.payload(issue),
          checklist_summary: Integrations::Checklists.summary(issue) }
      end
    end
  end
end
