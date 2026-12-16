# frozen_string_literal: true

module RedmineMcp
  # Which markup a project's text is written in, so a model writes Textile where
  # Redmine renders Textile. Core has one site-wide setting. The
  # redmine_per_project_formatting plugin, when installed, lets a project choose
  # its own, either for everything or for selected modules only.
  module TextFormatting
    ISSUES = 'issue_tracking'
    WIKI = 'wiki'

    # Appended to the server instructions rather than made part of
    # McpServer::INSTRUCTIONS, so it survives an administrator's replacement text.
    INSTRUCTIONS =
      'Issue descriptions, notes and wiki pages are written in Redmine\'s text formatting, which is ' \
      '%<format>s on this Redmine. A project can use another one: get_project, get_issue and ' \
      'get_wiki_page return it as text_formatting. Write text in that syntax%<warning>s.'

    NAMES = { 'textile' => 'Textile', 'markdown' => 'Markdown', 'common_mark' => 'CommonMark Markdown' }.freeze

    module_function

    # The format name as Redmine stores it: textile, common_mark, markdown, or
    # whatever another plugin registered. +module_name+ is a project module.
    def for(project, module_name)
      own = project.text_formatting_for(module_name) if project.respond_to?(:text_formatting_for)
      own.presence || site
    end

    def site
      Setting.text_formatting.to_s
    end

    def instructions
      format(INSTRUCTIONS, format: "#{NAMES.fetch(site, site)} (#{site})",
                           warning: site == 'textile' ? '; Markdown is not rendered where it is textile' : '')
    end
  end
end
