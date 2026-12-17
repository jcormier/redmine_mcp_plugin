# frozen_string_literal: true

module RedmineMcp
  # Provides typed access to plugin settings. Redmine returns symbol-keyed
  # defaults before the first save and string-keyed values afterward, so all
  # reads pass through an indifferent-access hash.
  module Settings
    DEFAULTS = {
      # Master switch. Off by default: installing the plugin must not open an
      # endpoint on somebody's Redmine without an explicit decision.
      'enabled' => 'false',

      # OAuth2 via Redmine core's Doorkeeper provider. The recommended mode:
      # per-user, per-scope, revocable from Administration -> Applications.
      'auth_oauth2' => 'true',
      # X-Redmine-API-Key header (or ?key=). Per-user, but carries the user's
      # full permissions with no scope narrowing.
      'auth_api_key' => 'true',
      # HTTP Basic, username/password or apikey:x. Off by default -- it sends
      # reusable credentials on every request.
      'auth_basic' => 'false',
      # An existing browser session cookie. Off by default and Origin-checked:
      # this is the only mode carrying ambient browser credentials, so it is
      # the only one exposed to cross-site request forgery.
      'auth_session' => 'false',

      'read_only' => 'true',
      # Write scopes OAuth clients request at sign-in when read-only is off.
      # An explicit list, never derived from the registered tools: every OAuth
      # application must allow each requested scope or Doorkeeper refuses the
      # sign-in with invalid_scope, so a plugin upgrade that adds a write tool
      # must not change what clients ask for. A new tool's scope is requested
      # only after an administrator ticks it. These are the scopes requested
      # before that rule existed, so upgraded installs keep asking for them.
      'sign_in_write_scopes' => %w[add_issues edit_issues manage_issue_relations add_issue_watchers
                                   add_issue_notes manage_versions edit_wiki_pages log_time
                                   edit_own_time_entries manage_subtasks set_notes_private].freeze,
      # Comma/newline separated extra Origins allowed to reach the endpoint.
      # The Redmine host itself is always allowed. Requests with no Origin
      # header (the usual case outside a browser) are unaffected.
      'allowed_origins' => '',
      # Names of tools an administrator turned off on the Tools tab. A list of
      # what is off, not of what is on, so a tool added by an upgrade or by
      # another plugin works without a visit to the settings page.
      'disabled_tools' => [].freeze,
      'max_results' => '100',
      # Where users should ask for a tool this server lacks, as an http(s) URL:
      # usually the new-issue page or issue list of a project on some Redmine,
      # not necessarily this one. Empty by default, which says nothing.
      'tool_request_url' => '',
      # Dynamic client registration (RFC 7591). Off by default: when on it opens
      # an unauthenticated endpoint where any caller can register an OAuth2
      # client, so turning it on must be an explicit decision.
      'dcr_enabled' => 'false',

      # Server-side download for upload_attachment_from_url. Off by default: it
      # makes the Redmine server fetch caller-supplied URLs (see UrlFetcher).
      'url_upload_enabled' => 'false',
      # Comma/newline separated host names, or *.example.com for subdomains.
      # Empty admits any host.
      'url_upload_allowed_hosts' => '',
      # Off by default, so loopback, private, link-local and other internal
      # addresses (cloud metadata included) stay unreachable.
      'url_upload_allow_private' => 'false'
    }.freeze

    ABSOLUTE_MAX_RESULTS = 1000

    class << self
      def all
        raw = Setting.plugin_redmine_mcp
        (raw.respond_to?(:to_h) ? raw.to_h : {}).with_indifferent_access
      end

      def [](key)
        all[key]
      end

      # Redmine stores checkbox settings as the strings '0'/'1' once saved, but
      # DEFAULTS uses 'true'/'false'. Accept both, plus real booleans.
      def bool(key)
        value = all[key]
        case value
        when true  then true
        when false, nil then false
        else %w[1 true yes on].include?(value.to_s.strip.downcase)
        end
      end

      def enabled?      = bool('enabled')
      def oauth2_auth?  = bool('auth_oauth2')
      def api_key_auth? = bool('auth_api_key')
      def basic_auth?   = bool('auth_basic')
      def session_auth? = bool('auth_session')
      def dcr_enabled?  = bool('dcr_enabled')
      def url_upload_enabled?       = bool('url_upload_enabled')
      def url_upload_allow_private? = bool('url_upload_allow_private')

      # Unlike the other switches, the safe value here is on: stored settings
      # replace the defaults as a whole, so a missing or unreadable value must
      # not open the write tools.
      def read_only?
        %w[0 false no off].exclude?(all['read_only'].to_s.strip.downcase)
      end

      # Settings saved before this key existed lack it, so they get the
      # default. A form save with every box unticked stores [""], which is an
      # empty selection rather than a missing one.
      def sign_in_write_scopes
        raw = all['sign_in_write_scopes']
        raw = DEFAULTS['sign_in_write_scopes'] if raw.nil?
        Array(raw).map { |scope| scope.to_s.strip }.reject(&:empty?).uniq
      end

      def disabled_tools
        Array(all['disabled_tools']).map { |name| name.to_s.strip }.reject(&:empty?).uniq
      end

      def tool_enabled?(name)
        !disabled_tools.include?(name.to_s)
      end

      def url_upload_allowed_hosts
        all['url_upload_allowed_hosts'].to_s.split(/[,\s]+/).map(&:strip).reject(&:blank?).map(&:downcase)
      end

      def max_results
        n = all['max_results'].to_i
        return 100 if n <= 0

        [n, ABSOLUTE_MAX_RESULTS].min
      end

      # nil unless the stored value is one http(s) URL. It is quoted into the
      # server instructions, so anything else is dropped, not passed on.
      def tool_request_url
        value = all['tool_request_url'].to_s.strip
        value.match?(%r{\Ahttps?://[^\s"<>]+\z}i) ? value : nil
      end

      def allowed_origins
        all['allowed_origins'].to_s.split(/[,\s]+/).map(&:strip).reject(&:blank?)
      end

      # The Origin policy shared by /mcp and /mcp/uploads. An absent Origin, the
      # usual case outside a browser, is accepted; a supplied one must be this
      # Redmine's own origin or an administrator-listed one.
      def origin_allowed?(origin, base_url)
        origin = origin.presence
        origin.nil? || origin == base_url || allowed_origins.include?(origin)
      end

      # Lets the caller distinguish a configuration error from bad credentials.
      def any_auth_mode?
        oauth2_auth? || api_key_auth? || basic_auth? || session_auth?
      end

      # Text an administrator edits on the settings page's Prompts tab, or
      # +default+ when the stored value is blank. The settings form blanks a
      # field left at its default before saving, so the built-in text, and any
      # later release's changes to it, stay in force until someone edits it.
      # Browsers submit textareas with CRLF line breaks; served text uses LF.
      # Pass +settings+ from one Settings.all when reading many keys at once.
      def text(key, default, settings = all)
        value = settings[key].to_s.gsub("\r\n", "\n")
        value.strip.empty? ? default : value
      end

      def server_instructions
        text('server_instructions', McpServer::INSTRUCTIONS)
      end
    end
  end
end
