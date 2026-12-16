# frozen_string_literal: true

module RedmineMcp
  module Tools
    class GetProject < Base
      tool_name 'get_project'
      title 'Get project'
      description 'Fetch one project by identifier or numeric id, with its enabled modules, trackers and ' \
                  'visible custom field values, and ' \
                  'with its issue categories and versions if you may view issues.'
      permission :view_project
      input_schema(
        'type' => 'object',
        'properties' => {
          'project' => { 'type' => %w[string integer],
                         'description' => 'Project identifier or numeric id.' }
        },
        'required' => %w[project],
        'additionalProperties' => false
      )

      private

      def perform(arguments)
        project = fetch_project(arguments['project'])
        data = {
          id: project.id,
          url: project_url(project),
          identifier: project.identifier,
          name: project.name,
          description: project.description,
          homepage: project.homepage,
          status: project.status,
          is_public: project.is_public?,
          parent_id: project.parent_id,
          created_on: iso(project.created_on),
          updated_on: iso(project.updated_on),
          enabled_modules: project.enabled_module_names.sort,
          # The markup this project's text is written in. The two differ only
          # where a per-project formatting plugin is set up that way.
          text_formatting: { issues: TextFormatting.for(project, TextFormatting::ISSUES),
                             wiki: TextFormatting.for(project, TextFormatting::WIKI) },
          trackers: project.trackers.map { |t| { id: t.id, name: t.name } },
          custom_fields: ProjectCustomFields.values(project, user)
        }
        # Left out rather than empty, which would read as "the project has none".
        if user.allowed_to?(:view_issues, project)
          data[:issue_categories] = project.issue_categories.map { |c| { id: c.id, name: c.name } }
          data[:versions] = project.shared_versions.map { |v| { id: v.id, name: v.name, status: v.status } }
        end
        data
      end
    end
  end
end
