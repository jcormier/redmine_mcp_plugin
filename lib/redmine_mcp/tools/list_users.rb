# frozen_string_literal: true

module RedmineMcp
  module Tools
    class ListUsers < Base
      tool_name 'list_users'
      title 'List users'
      description 'Search the users visible to the authenticated user, by name or login. ' \
                  'A login is returned only where this Redmine lets the authenticated user see it. ' \
                  'User custom fields can be returned and filtered on; only the fields this Redmine ' \
                  'shows the authenticated user are used, and a user whose details it hides comes ' \
                  'back without custom_fields.'
      input_schema(
        'type' => 'object',
        'properties' => {
          'name' => { 'type' => 'string', 'description' => 'Case-insensitive substring of login, first or last name.' },
          'custom_fields' => UserCustomFields::FILTER_SCHEMA,
          'include_custom_fields' => { 'type' => 'boolean',
                                       'description' => 'Also return each user\'s custom fields, including ' \
                                                        'the ones not filled in. Defaults to false.' },
          'offset' => { 'type' => 'integer', 'minimum' => 0,
                        'description' => 'Rows to skip, for paging past the server cap. Defaults to 0.' },
          'limit' => { 'type' => 'integer', 'minimum' => 1 }
        },
        'additionalProperties' => false
      )

      private

      def perform(arguments)
        # Principal.visible enforces role-level users_visibility; User.all would
        # expose directory records the caller cannot see elsewhere in Redmine.
        scope = Principal.visible(user).where(type: 'User').active

        if (needle = arguments['name'].presence)
          pattern = "%#{ActiveRecord::Base.sanitize_sql_like(needle.to_s)}%"
          scope = scope.where(
            'LOWER(users.login) LIKE LOWER(:p) OR LOWER(users.firstname) LIKE LOWER(:p) OR LOWER(users.lastname) LIKE LOWER(:p)',
            p: pattern
          )
        end

        scope = UserCustomFields.filter(scope, arguments['custom_fields'], user)
        with_fields = arguments['include_custom_fields'] == true

        limit  = limit_for(arguments)
        offset = offset_for(arguments)
        rows   = scope.order(:lastname, :firstname, :id).offset(offset).limit(limit).map do |principal|
          row = { id: principal.id }
          row[:login] = principal.login if UserDetails.login_visible?(principal, user)
          row[:name] = principal.name
          fields = UserCustomFields.values(principal, user) if with_fields
          row[:custom_fields] = fields unless fields.nil?
          row
        end
        paged(total: scope.count, offset: offset, key: :users, rows: rows)
      end
    end
  end
end
