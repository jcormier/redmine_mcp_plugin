# frozen_string_literal: true

module RedmineMcp
  module Tools
    class GetWikiPage < Base
      tool_name 'get_wiki_page'
      title 'Get wiki page'
      description 'Fetch the text of one wiki page, with the metadata of its attached files.'
      permission :view_wiki_pages
      input_schema(
        'type' => 'object',
        'properties' => {
          'project' => { 'type' => %w[string integer],
                         'description' => 'Project identifier or numeric id.' },
          'title' => { 'type' => 'string', 'description' => 'Wiki page title.' }
        },
        'required' => %w[project title],
        'additionalProperties' => false
      )

      private

      def perform(arguments)
        project = fetch_project(arguments['project'])
        wiki    = fetch_wiki(project)

        page = wiki.find_page(arguments['title'].to_s)
        raise ToolError, "No wiki page titled #{arguments['title'].inspect}" if page.nil? || !page.visible?(user)

        # A redirect can lead to a page that was moved to another project.
        {
          title: page.title,
          url: wiki_page_url(page.project, page),
          project_identifier: page.project.identifier,
          version: page.content&.version,
          text: page.content&.text,
          text_formatting: TextFormatting.for(page.project, TextFormatting::WIKI),
          updated_on: iso(page.updated_on),
          **attachments_of(page)
        }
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
