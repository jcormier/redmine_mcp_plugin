# frozen_string_literal: true

module RedmineMcp
  module Tools
    # Redmine's own search box as a tool: one query across issues, wiki pages,
    # news, documents, changesets, forum messages and projects, ranked by core's
    # Redmine::Search::Fetcher. search_issues stays the tool for filtering issues.
    class Search < Base
      # Core search type => the permission that lets a user see that type. Types
      # other plugins register are not searched: nothing here says which scope
      # would cover them.
      TYPES = {
        'issues' => :view_issues,
        'wiki_pages' => :view_wiki_pages,
        'news' => :view_news,
        'documents' => :view_documents,
        'changesets' => :view_changesets,
        'messages' => :view_messages,
        'projects' => :view_project
      }.freeze

      ATTACHMENT_MODES = { 'no' => '0', 'also' => '1', 'only' => 'only' }.freeze

      EXCERPT_CHARS = 300

      tool_name 'search'
      title 'Search everything'
      description 'Search all of Redmine with one query, as its search box does: issues, wiki pages, news, ' \
                  'documents, changesets (commit messages), forum messages and projects. Results are ranked ' \
                  'across types, newest first, each with an excerpt and a url. A type is searched only where ' \
                  'you may view it; searched_types says which were. To filter issues by field use search_issues.'
      permission :view_project
      input_schema(
        'type' => 'object',
        'properties' => {
          'query' => { 'type' => 'string',
                       'description' => 'Words to look for, each at least two characters. Quote a phrase to ' \
                                        'keep it together. Case-insensitive substring match.' },
          'project' => { 'type' => %w[string integer],
                         'description' => 'Search one project only (identifier or numeric id). Defaults to ' \
                                          'every project you can see.' },
          'include_subprojects' => { 'type' => 'boolean',
                                     'description' => 'With project: also search its subprojects. Defaults to false.' },
          'types' => { 'type' => 'array', 'items' => { 'type' => 'string', 'enum' => TYPES.keys },
                       'description' => 'Only these kinds of results. Defaults to all.' },
          'all_words' => { 'type' => 'boolean',
                           'description' => 'true (default) requires every word; false matches any of them.' },
          'titles_only' => { 'type' => 'boolean',
                             'description' => 'Match titles and subjects only, not the body text. Defaults to false.' },
          'open_issues_only' => { 'type' => 'boolean', 'description' => 'Leave out closed issues. Defaults to false.' },
          'attachments' => { 'type' => 'string', 'enum' => ATTACHMENT_MODES.keys,
                             'description' => 'Whether to match attachment file names and descriptions: no ' \
                                              '(default), also, or only.' },
          'offset' => { 'type' => 'integer', 'minimum' => 0,
                        'description' => 'Rows to skip, for paging past the server cap. Defaults to 0.' },
          'limit' => { 'type' => 'integer', 'minimum' => 1, 'description' => 'Maximum results to return.' }
        },
        'required' => %w[query],
        'additionalProperties' => false
      )

      private

      def perform(arguments)
        project = arguments['project'].present? ? fetch_project(arguments['project']) : nil
        types = searched_types(arguments['types'], project)
        raise ToolError, 'You may not view any of those kinds of content here' if types.empty?

        fetcher = Redmine::Search::Fetcher.new(arguments['query'].to_s, user, types, projects_for(project, arguments),
                                               **options(arguments))
        raise ToolError, 'query needs at least one word of two or more characters' if fetcher.tokens.blank?

        offset = offset_for(arguments)
        rows = fetcher.results(offset, limit_for(arguments)).map { |record| row(record, fetcher.tokens) }
        paged(total: fetcher.result_count, offset: offset, key: :results, rows: rows)
          .merge(count_by_type: fetcher.result_count_by_type.to_h, searched_types: types)
      end

      # The requested types the caller may view, in the project or anywhere.
      # allowed_to? applies the token's scopes as well as the roles.
      def searched_types(requested, project)
        wanted = requested.present? ? TYPES.keys & Array(requested).map(&:to_s) : TYPES.keys
        wanted &= Redmine::Search.available_search_types
        wanted -= ['projects'] if project
        wanted.select do |type|
          project ? user.allowed_to?(TYPES[type], project) : user.allowed_to?(TYPES[type], nil, global: true)
        end
      end

      def projects_for(project, arguments)
        return nil if project.nil?

        arguments['include_subprojects'] == true ? project.self_and_descendants.to_a : project
      end

      def options(arguments)
        { all_words: arguments['all_words'] != false,
          titles_only: arguments['titles_only'] == true,
          open_issues: arguments['open_issues_only'] == true,
          attachments: ATTACHMENT_MODES.fetch(arguments['attachments'].to_s, '0'),
          cache: false, params: {} }
      end

      def row(record, tokens)
        project = record.respond_to?(:project) ? record.project : nil
        { type: record.event_type.to_s, id: record.id, title: record.event_title.to_s,
          url: url_of(record), project_identifier: project&.identifier,
          datetime: iso(record.event_datetime), excerpt: excerpt(record.event_description.to_s, tokens) }.compact
      end

      # Core describes a result's page as route parameters.
      def url_of(record)
        target = record.event_url
        return nil unless target.is_a?(Hash)

        path = Rails.application.routes.url_helpers.url_for(target.merge(only_path: true, script_name: ''))
        "#{public_base_url}#{path}"
      rescue ActionController::UrlGenerationError
        nil
      end

      # The stretch of text around the first matching word, so a hit in a long
      # page does not bring the whole page along.
      def excerpt(text, tokens)
        return nil if text.blank?

        hit = tokens.filter_map { |token| text.downcase.index(token.downcase) }.min || 0
        start = [hit - (EXCERPT_CHARS / 3), 0].max
        piece = text[start, EXCERPT_CHARS].to_s
        "#{'...' if start.positive?}#{piece}#{'...' if start + EXCERPT_CHARS < text.length}"
      end
    end
  end
end
