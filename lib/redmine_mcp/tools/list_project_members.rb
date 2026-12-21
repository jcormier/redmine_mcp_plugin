# frozen_string_literal: true

module RedmineMcp
  module Tools
    # The members of a project with their roles, as core's members API lists
    # them (a public permission there: anyone who sees the project). Narrower
    # than core in one way: a member the caller's users_visibility hides is
    # left out, so this cannot list people list_users would not.
    class ListProjectMembers < Base
      tool_name 'list_project_members'
      title 'List project members'
      description 'List the users and groups that are members of a project, each with its roles. ' \
                  'Members you may not see elsewhere in this Redmine are left out.'
      permission :view_project
      input_schema(
        'type' => 'object',
        'properties' => {
          'project' => { 'type' => %w[string integer],
                         'description' => 'Project identifier or numeric id.' },
          'role' => { 'type' => 'string', 'description' => 'Only members holding this role, by name.' },
          'offset' => { 'type' => 'integer', 'minimum' => 0,
                        'description' => 'Rows to skip, for paging past the server cap. Defaults to 0.' },
          'limit' => { 'type' => 'integer', 'minimum' => 1 }
        },
        'required' => %w[project],
        'additionalProperties' => false
      )

      private

      def perform(arguments)
        project = fetch_project(arguments['project'])
        authorize!(:view_project, project)

        scope = project.memberships.joins(:principal).merge(Principal.visible(user))
        if (name = arguments['role'].presence)
          role = Role.givable.find_by('LOWER(name) = LOWER(?)', name.to_s.strip)
          raise ToolError, "No role named #{name.inspect}" if role.nil?

          scope = scope.where(id: MemberRole.where(role_id: role.id).select(:member_id))
        end

        limit  = limit_for(arguments)
        offset = offset_for(arguments)
        rows   = scope.includes(:principal, member_roles: :role).order('users.lastname', 'users.firstname', 'members.id')
                      .offset(offset).limit(limit).map { |member| row(member) }
        paged(total: scope.count, offset: offset, key: :members, rows: rows)
      end

      def row(member)
        principal = member.principal
        data = identity(principal)
        data[:login] = principal.login if principal.is_a?(User) && UserDetails.login_visible?(principal, user)
        data.merge(roles: member.member_roles.select(&:role).map { |member_role| role_row(member_role) })
      end

      # inherited: the role comes from a group the member is in, not from a
      # membership of its own.
      def role_row(member_role)
        { name: member_role.role.name, inherited: member_role.inherited_from.present? }
      end
    end
  end
end
