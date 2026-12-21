# frozen_string_literal: true

module RedmineMcp
  # What create_version and update_version share.
  module VersionAttributes
    private

    # Core applies this limit in VersionsController; the model accepts any value.
    def authorize_sharing!(version, sharing)
      allowed = version.allowed_sharings(user)
      return if sharing.nil? || allowed.include?(sharing)

      raise ToolError, "You may not share a version of this project with #{sharing.inspect}; " \
                       "allowed values: #{allowed.join(', ')}"
    end

    def version_row(version)
      {
        id: version.id,
        url: version_url(version),
        name: version.name,
        project_identifier: version.project.identifier,
        description: version.description.presence,
        status: version.status,
        sharing: version.sharing,
        due_date: version.due_date&.iso8601,
        wiki_page_title: version.wiki_page_title.presence,
        created_on: iso(version.created_on),
        updated_on: iso(version.updated_on)
      }.compact
    end
  end
end
