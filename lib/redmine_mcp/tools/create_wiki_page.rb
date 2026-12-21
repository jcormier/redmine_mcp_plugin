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
                  'For a small change to a long page use text_edits. parent puts the page under another one. ' \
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
          'parent' => { 'type' => 'string',
                        'description' => 'Title of the page this one goes under, in the same wiki, or "none" ' \
                                         'for the top level. Moving a page that already exists needs ' \
                                         'permission to rename wiki pages.' },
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
        moved = set_parent!(page, wiki, arguments)
        raise ToolError, 'Give text, text_edits, uploads or parent' if text.nil? && uploads.empty? && !moved

        # Core's wiki#add_attachment needs no more than this tool already
        # checked: edit_wiki_pages and WikiPage#editable_by?.
        attached = Uploads.queue!(page, user, uploads)
        text.nil? ? save_without_text!(page) : save_text!(page, text, arguments['comments'])

        {
          title: page.title,
          url: wiki_page_url(project, page),
          project_identifier: project.identifier,
          parent: page.parent&.title,
          version: page.content&.version,
          created: was_new,
          updated_on: iso(page.updated_on),
          attachments: (Uploads.summarize(attached) if attached.any?)
        }.compact
      end

      # Sets the parent named in the call. True when that changes anything.
      # Core lets edit_wiki_pages place a new page, and asks rename_wiki_pages
      # to move one that exists (WikiPage's safe attribute parent_id).
      def set_parent!(page, wiki, arguments)
        return false unless arguments.key?('parent')

        name = arguments['parent'].to_s.strip
        raise ToolError, 'parent must not be empty; pass "none" for the top level' if name.empty?

        parent = name.casecmp?('none') ? nil : parent_page(wiki, name)
        return false if page.parent_id == parent&.id

        unless page.new_record? || user.allowed_to?(:rename_wiki_pages, page.project)
          raise ToolError, 'Moving an existing wiki page needs the rename_wiki_pages permission, ' \
                           'which you or this connection do not have'
        end
        page.parent = parent
        true
      end

      def parent_page(wiki, name)
        parent = wiki.find_page(name, with_redirect: false)
        return parent if parent&.visible?(user)

        raise ToolError, "No wiki page titled #{name.inspect} in this wiki to use as parent"
      end

      # Attaches the queued uploads and stores a changed parent, leaving the
      # text and its history alone.
      def save_without_text!(page)
        if page.changed? && !page.save
          raise ToolError, "Could not save wiki page: #{page.errors.full_messages.join('; ')}"
        end

        page.attach_saved_attachments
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
