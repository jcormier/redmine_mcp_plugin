# frozen_string_literal: true

module RedmineMcp
  module Tools
    class RemoveIssueRelation < Base
      tool_name 'remove_issue_relation'
      title 'Remove issue relation'
      description 'Remove the link between two issues. Takes the relation id that get_issue returns ' \
                  'with include_relations. The issues themselves are not changed.'
      permission :manage_issue_relations
      write true
      destructive true
      input_schema(
        'type' => 'object',
        'properties' => {
          'relation_id' => { 'type' => 'integer',
                             'description' => 'Relation id, from get_issue with include_relations.' }
        },
        'required' => %w[relation_id],
        'additionalProperties' => false
      )

      private

      def perform(arguments)
        relation = IssueRelation.find_by(id: arguments['relation_id'].to_i)
        # The same message for a missing relation and one between issues the
        # caller cannot see. visible? needs both ends visible.
        if relation.nil? || !relation.visible?(user)
          raise ToolError, "No visible relation with id #{arguments['relation_id'].inspect}"
        end
        # Core's rule (IssueRelation#deletable?): manage_issue_relations on
        # either issue's project.
        raise ToolError, 'You do not have permission to do that' unless relation.deletable?(user)

        summary = { id: relation.id, issue_from_id: relation.issue_from_id, issue_to_id: relation.issue_to_id,
                    relation_type: relation.relation_type }
        # Writes the "relation deleted" line into both issues' history, as the UI does.
        relation.init_journals(user)
        raise ToolError, 'Could not remove the relation' unless relation.destroy

        { deleted: true, relation: summary }
      end
    end
  end
end
