# frozen_string_literal: true

module RedmineMcp
  module Tools
    class ListProjects < Base
      tool_name 'list_projects'
      title 'List projects'
      description 'List the Redmine projects visible to the authenticated user, optionally filtered by name, ' \
                  'status, parent, membership or custom field values.'
      permission :view_project
      input_schema(
        'type' => 'object',
        'properties' => {
          'name' => { 'type' => 'string',
                      'description' => 'Optional case-insensitive substring to filter project name or identifier by.' },
          'status' => { 'type' => 'string', 'enum' => %w[active closed all],
                        'description' => 'Project status. Defaults to all, which is active and closed projects; ' \
                                         'archived projects are never listed.' },
          'parent' => { 'type' => %w[string integer],
                        'description' => 'Only subprojects of this project (identifier or numeric id), at any ' \
                                         'depth. "none" lists top-level projects only.' },
          'member' => { 'type' => 'boolean',
                        'description' => 'true lists only projects you are a member of, false only the others.' },
          'is_public' => { 'type' => 'boolean', 'description' => 'Only public (true) or only non-public (false) projects.' },
          'custom_fields' => ProjectCustomFields::FILTER_SCHEMA,
          'include_custom_fields' => { 'type' => 'boolean',
                                       'description' => 'Return each project\'s visible custom field values. ' \
                                                        'Defaults to false.' },
          'offset' => { 'type' => 'integer', 'minimum' => 0,
                        'description' => 'Rows to skip, for paging past the server cap. Defaults to 0.' },
          'limit' => { 'type' => 'integer', 'description' => 'Maximum projects to return.', 'minimum' => 1 }
        },
        'additionalProperties' => false
      )

      private

      def perform(arguments)
        scope = Project.visible(user).order(:lft)
        if (needle = arguments['name'].presence)
          pattern = "%#{ActiveRecord::Base.sanitize_sql_like(needle.to_s)}%"
          scope = scope.where('LOWER(projects.name) LIKE LOWER(:p) OR LOWER(projects.identifier) LIKE LOWER(:p)', p: pattern)
        end

        scope = filtered(scope, arguments)

        limit  = limit_for(arguments)
        offset = offset_for(arguments)
        with_fields = arguments['include_custom_fields'] == true
        paged(total: scope.count, offset: offset, key: :projects,
              rows: scope.offset(offset).limit(limit).map { |project| summarise(project, with_fields) })
      end

      def filtered(scope, arguments)
        case arguments['status']
        when 'active' then scope = scope.where(status: Project::STATUS_ACTIVE)
        when 'closed' then scope = scope.where(status: Project::STATUS_CLOSED)
        end

        if arguments.key?('parent')
          if arguments['parent'].to_s.strip.casecmp('none').zero?
            scope = scope.where(parent_id: nil)
          else
            parent = fetch_project(arguments['parent'])
            scope = scope.where('projects.lft > ? AND projects.rgt < ?', parent.lft, parent.rgt)
          end
        end

        unless arguments['member'].nil?
          mine = user.memberships.select(:project_id)
          scope = arguments['member'] ? scope.where(id: mine) : scope.where.not(id: mine)
        end
        scope = scope.where(is_public: arguments['is_public']) unless arguments['is_public'].nil?

        ProjectCustomFields.filter(scope, arguments['custom_fields'], user)
      end

      def summarise(project, with_fields)
        row = base_summary(project)
        row[:custom_fields] = ProjectCustomFields.values(project, user) if with_fields
        row
      end

      def base_summary(project)
        {
          id: project.id,
          url: project_url(project),
          identifier: project.identifier,
          name: project.name,
          description: project.description,
          status: project.status,
          is_public: project.is_public?,
          parent_id: project.parent_id,
          created_on: iso(project.created_on),
          updated_on: iso(project.updated_on)
        }
      end
    end
  end
end
