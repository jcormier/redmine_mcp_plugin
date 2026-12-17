# frozen_string_literal: true

module RedmineMcp
  module Tools
    # Create-or-update (upsert): writes a wiki page, replacing the text when the
    # page already exists. Non-destructive because wiki pages are versioned, so
    # a rewrite keeps prior revisions; idempotent because repeating the same
    # text converges on the same page. Gated on edit_wiki_pages, which core maps
    # to new/edit/update; manage_wiki is module-level admin (delete/rename/
    # protect) and does not authorize page creation.
    class CreateWikiPage < Base
      tool_name 'create_wiki_page'
      title 'Create or update wiki page'
      description 'Create a wiki page, replace or edit the text of an existing one, or attach files to one. ' \
                  'For a small change to a long page use text_edits. ' \
                  'Attaching files without text leaves the page text and its history as they are.'
      permission :edit_wiki_pages
      write true
      annotations(read_only_hint: false, destructive_hint: false, idempotent_hint: true)
      input_schema(
        'type' => 'object',
        'properties' => {
          'project' => { 'type' => %w[string integer],
                         'description' => 'Project identifier or numeric id.' },
          'title' => { 'type' => 'string', 'description' => 'Wiki page title.' },
          'text' => { 'type' => 'string',
                      'description' => 'Full page text, replacing any existing text, in the wiki\'s ' \
                                       'text_formatting (see get_project or get_wiki_page). Required for a new page; ' \
                                       'omit it to only attach files to an existing page.' },
          'text_edits' => TextEdits::SCHEMA,
          'expected_version' => { 'type' => 'integer', 'minimum' => 1,
                                  'description' => 'The page version you read (version from get_wiki_page). ' \
                                                   'The call is refused if the page has changed since.' },
          'comments' => { 'type' => 'string', 'description' => 'Optional edit comment.' },
          'uploads' => Uploads::SCHEMA
        },
        'required' => %w[project title],
        'additionalProperties' => false
      )

      private

      def perform(arguments)
        project = fetch_project(arguments['project'])
        unless project.module_enabled?(:wiki)
          raise ToolError, "The wiki module is not enabled for project #{project.identifier}"
        end

        authorize!(:edit_wiki_pages, project)
        wiki = project.wiki
        raise ToolError, "Project #{project.identifier} has no wiki" if wiki.nil?

        title = arguments['title'].to_s
        # Core reads a blank title as the start page, which this would overwrite.
        raise ToolError, 'title must not be empty' if title.blank?

        page = wiki.find_or_new_page(title)
        # A page moved to another project leaves a redirect behind. Everything
        # authorized so far concerns this project, and the other one may not even
        # be visible to the caller.
        if page.wiki_id != wiki.id
          raise ToolError, "Wiki page #{title.inspect} was moved to another project. " \
                           'get_wiki_page shows which one, if you may read it'
        end

        # edit_wiki_pages alone does not cover protected pages: core's
        # WikiController#edit/#update also require WikiPage#editable_by?, which
        # demands protect_wiki_pages once a page is protected. user carries the
        # token's OAuth scopes here, so the check is scope-narrowed as well.
        raise ToolError, 'You do not have permission to do that' unless page.editable_by?(user)

        was_new = page.new_record?
        check_version!(page, arguments['expected_version'], title)
        text    = edited_text(page, arguments, title)
        uploads = Array(arguments['uploads'])
        if was_new && text.nil?
          raise ToolError, "Wiki page #{title.inspect} does not exist yet; text is required to create it"
        end
        raise ToolError, 'Give text, text_edits or uploads' if text.nil? && uploads.empty?

        # Core's wiki#add_attachment needs no more than this tool already
        # checked: edit_wiki_pages and WikiPage#editable_by?.
        attached = Uploads.queue!(page, user, uploads)
        text.nil? ? page.attach_saved_attachments : save_text!(page, text, arguments['comments'])

        {
          title: page.title,
          url: wiki_page_url(project, page),
          project_identifier: project.identifier,
          version: page.content&.version,
          created: was_new,
          updated_on: iso(page.updated_on),
          attachments: (Uploads.summarize(attached) if attached.any?)
        }.compact
      end

      # Wiki content has optimistic locking in core, but only within one request;
      # this is the check across a read and a later write.
      def check_version!(page, expected, title)
        return if expected.nil?

        current = page.content&.version
        return if current == expected.to_i

        raise ToolError, "Wiki page #{title.inspect} does not exist, so it has no version #{expected}" if current.nil?

        raise ToolError, "Wiki page #{title.inspect} is at version #{current}, not #{expected}: it changed since " \
                         'you read it. Read it again with get_wiki_page and redo the change'
      end

      # The full new text, from text or from text_edits on the current text; nil
      # when the call changes no text.
      def edited_text(page, arguments, title)
        return arguments['text'] unless arguments.key?('text_edits')
        raise ToolError, 'Give text or text_edits, not both' unless arguments['text'].nil?
        if page.new_record?
          raise ToolError, "Wiki page #{title.inspect} does not exist yet; text_edits needs an existing page"
        end

        TextEdits.apply(page.content&.text, arguments['text_edits'], what: 'text')
      end

      # Saving the page attaches the queued uploads through core's after_save.
      def save_text!(page, text, comments)
        content = page.content || WikiContent.new(page: page)
        content.text = text.to_s
        content.comments = comments.presence
        content.author = user
        return if page.save_with_content(content)

        messages = (page.errors.full_messages + content.errors.full_messages).uniq
        raise ToolError, "Could not save wiki page: #{messages.join('; ')}"
      end
    end
  end
end
