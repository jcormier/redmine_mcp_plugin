# frozen_string_literal: true

module RedmineMcp
  module Tools
    class GetWikiPage < Base
      tool_name 'get_wiki_page'
      title 'Get wiki page'
      description 'Fetch the text of one wiki page, with the metadata of its attached files (read one ' \
                  'with get_attachment). Pass version for the text as it was at an earlier version.'
      permission :view_wiki_pages
      input_schema(
        'type' => 'object',
        'properties' => {
          'project' => { 'type' => %w[string integer],
                         'description' => 'Project identifier or numeric id.' },
          'title' => { 'type' => 'string', 'description' => 'Wiki page title.' },
          'version' => { 'type' => 'integer', 'minimum' => 1,
                         'description' => 'An earlier version to read instead of the latest ' \
                                          '(1 up to latest_version). Needs permission to view wiki history.' }
        },
        'required' => %w[project title],
        'additionalProperties' => false
      )

      # Core requires view_wiki_edits for any version named in the request,
      # the latest included.
      def self.required_permissions(arguments = {}, user: User.current)
        permissions = super
        permissions += %i[view_wiki_edits] unless arguments['version'].nil?
        permissions
      end

      private

      def perform(arguments)
        project = fetch_project(arguments['project'])
        wiki    = fetch_wiki(project)

        page = wiki.find_page(arguments['title'].to_s)
        raise ToolError, "No wiki page titled #{arguments['title'].inspect}" if page.nil? || !page.visible?(user)

        content = content_of(page, arguments['version'])
        parent = page.parent
        # A redirect can lead to a page that was moved to another project.
        {
          title: page.title,
          url: wiki_page_url(page.project, page),
          project_identifier: page.project.identifier,
          parent: (parent.title if parent&.visible?(user)),
          version: content&.version,
          latest_version: page.content&.version,
          text: content&.text,
          text_formatting: TextFormatting.for(page.project, TextFormatting::WIKI),
          author: identity(content&.author),
          comments: content&.comments.presence,
          updated_on: iso(content&.updated_on || page.updated_on),
          **attachments_of(page)
        }
      end

      # The latest content, or the page as it was at +version+.
      def content_of(page, version)
        return page.content if version.nil?

        authorize!(:view_wiki_edits, page.project)
        page.content_for_version(version.to_i) ||
          raise(ToolError, "Wiki page #{page.title.inspect} has no version #{version}; " \
                           "the latest is #{page.content&.version.inspect}")
      end

      # Metadata of the page's files, capped like any list. The bytes are read
      # through the attachment Resource each row names.
      def attachments_of(page)
        return { attachments_count: 0, attachments: [] } unless page.attachments_visible?(user)

        files = page.attachments.sort_by(&:id)
        rows = files.first(Settings.max_results).map do |attachment|
          attachment_row(attachment, "redmine://attachments/#{attachment.id}")
        end
        { attachments_count: files.size, attachments: rows }
      end

      def content_blocks(payload)
        resource_links(payload[:attachments])
      end
    end
  end
end
