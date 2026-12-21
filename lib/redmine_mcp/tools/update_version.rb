# frozen_string_literal: true

module RedmineMcp
  module Tools
    # Changes a version the way core's versions#update does. Closing or locking
    # is reversible (set status back to open), so this is not destructive;
    # destroying a version is deliberately not surfaced.
    class UpdateVersion < Base
      include VersionAttributes

      tool_name 'update_version'
      title 'Update version'
      description 'Change a version (milestone): its name, description, target date, status (open, ' \
                  'locked, closed), sharing or wiki page. Only the fields you pass change. ' \
                  'list_versions gives the ids.'
      permission :manage_versions
      write true
      annotations(read_only_hint: false, destructive_hint: false, idempotent_hint: true)
      input_schema(
        'type' => 'object',
        'properties' => {
          'id' => { 'type' => 'integer', 'description' => 'Version id.' },
          'name' => { 'type' => 'string', 'description' => 'New name.' },
          'description' => { 'type' => 'string', 'description' => 'New description; an empty string clears it.' },
          'due_date' => { 'type' => 'string',
                          'description' => 'Target date, ISO-8601, or "none" to clear it.' },
          'status' => { 'type' => 'string', 'enum' => %w[open locked closed],
                        'description' => 'Issues can be assigned only to an open version.' },
          'sharing' => { 'type' => 'string', 'enum' => %w[none descendants hierarchy tree system],
                         'description' => 'hierarchy and tree need manage_versions on the root project, ' \
                                          'system needs admin.' },
          'wiki_page_title' => { 'type' => 'string', 'description' => 'An empty string clears it.' }
        },
        'required' => %w[id],
        'additionalProperties' => false
      )

      CHANGEABLE = %w[name description due_date status sharing wiki_page_title].freeze

      private

      def perform(arguments)
        version = fetch_version(arguments['id'])
        # A version shared into a project is changed only from its own.
        authorize!(:manage_versions, version.project)

        attributes = changes(arguments)
        raise ToolError, "Give at least one of #{CHANGEABLE.join(', ')}" if attributes.empty?

        authorize_sharing!(version, attributes['sharing'])
        version.safe_attributes = attributes
        raise ToolError, "Could not update version: #{version.errors.full_messages.join('; ')}" unless version.save

        version_row(version.reload)
      end

      # Same wording whether the version is missing or in a project the caller
      # cannot see.
      def fetch_version(id)
        version = Version.visible(user).find_by(id: self.class.numeric_id(id))
        version || raise(ToolError, "No visible version with id #{id.inspect}")
      end

      def changes(arguments)
        attributes = arguments.slice('description', 'wiki_page_title', 'status', 'sharing').transform_values(&:to_s)
        if arguments.key?('name')
          attributes['name'] = arguments['name'].to_s.strip
          raise ToolError, 'name must not be empty' if attributes['name'].empty?
        end
        attributes['due_date'] = due_date(arguments['due_date']) if arguments.key?('due_date')
        attributes
      end

      def due_date(value)
        text = value.to_s.strip
        return '' if text.casecmp?('none')

        Date.iso8601(text).iso8601
      rescue ArgumentError
        raise ToolError, "due_date must be an ISO-8601 date or \"none\", not #{value.inspect}"
      end
    end
  end
end
