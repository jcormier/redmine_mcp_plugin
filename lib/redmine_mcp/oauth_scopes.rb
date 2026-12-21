# frozen_string_literal: true

module RedmineMcp
  # The scopes advertised for a client's initial authorization, through the
  # protected-resource metadata and the unauthenticated /mcp challenge.
  #
  # With read-only mode on this is the read bootstrap alone. With writes
  # enabled it also carries the write scopes an administrator selected
  # (Settings.sign_in_write_scopes), because Claude does not accumulate step-up
  # grants: each step-up re-registers with only the advertised scopes plus the
  # one challenged scope, and a reconnect falls back to the advertised scopes,
  # so a write scope that is reachable only through step-up never survives.
  # Advertising them up front is safe because effective authority stays the
  # intersection of role permissions and token scopes, and the user consents to
  # the list.
  #
  # The selection is never derived from the registry: an upgrade or another
  # plugin that registers a write tool must not add a scope the OAuth
  # applications may not allow, which would fail every sign-in with
  # invalid_scope.
  #
  # `admin` and `edit_time_entries` are not offered and remain step-up only: the
  # user is not meant to hand administrator authority to a client by default,
  # and the time entry tools touch only the caller's own entries, which
  # `edit_own_time_entries` already covers.
  module OauthScopes
    # Argument-dependent write permissions offered next to the write tools'
    # primary scopes: `manage_subtasks` gates parent_issue_id on create_issue and
    # update_issue, `set_notes_private` gates private notes on add_issue_note and
    # update_issue, and the two private-issue permissions gate is_private on
    # create_issue and update_issue, and `rename_wiki_pages` gates parent on
    # create_wiki_page for a page that exists. The last three are not in the
    # default selection.
    ADDITIONAL_WRITE_SCOPES = %w[manage_subtasks set_notes_private
                                 set_issues_private set_own_issues_private
                                 rename_wiki_pages].freeze

    NEVER_OFFERED = %w[admin edit_time_entries].freeze

    module_function

    def initial
      offered = Settings.read_only? ? offered_read_scopes : offered_scopes
      selected = Settings.sign_in_write_scopes
      (OAUTH_BOOTSTRAP_SCOPES + offered.select { |scope| selected.include?(scope) }).uniq
    end

    # Everything an administrator may add to the read bootstrap at sign-in.
    def offered_scopes
      offered_read_scopes + offered_write_scopes
    end

    # Core read permissions outside the bootstrap. They matter for two things:
    # reading an attachment on a document, a project or version file, a forum
    # message or a news item, finding documents, messages, news and
    # changesets with the search tool, and reading an old version of a wiki
    # page.
    OPTIONAL_READ_SCOPES = %w[view_documents view_files view_messages view_news view_changesets
                              view_wiki_edits].freeze

    # Read scopes outside the bootstrap: the core ones above and those
    # of optional host plugins. They are selected like the write scopes, not
    # added to the bootstrap, because an OAuth application created before they
    # were offered does not allow them. Unlike the write scopes they are also
    # requested in read-only mode.
    def offered_read_scopes
      OPTIONAL_READ_SCOPES + (Integrations.checklists? ? %w[view_checklists] : [])
    end

    # Write scopes an administrator may request at sign-in, in registry order:
    # each registered write tool's primary permission, then
    # ADDITIONAL_WRITE_SCOPES. A selected scope outside this list is ignored.
    def offered_write_scopes
      primary = Registry.all.select(&:write?).filter_map(&:mcp_permission).map(&:to_s)
      (primary + ADDITIONAL_WRITE_SCOPES).uniq - NEVER_OFFERED
    end

    # Whether a connection holding the +granted+ token scopes can exercise every
    # one of +permissions+, now or after signing in again. A token never gains
    # scopes in place; the client must sign in again, and that requests
    # `initial`. nil +granted+ is a mode without token scopes. The admin scope
    # stands in for any permission, as it does in Redmine.
    def obtainable?(granted, permissions)
      return true if granted.nil?

      held = granted.map(&:to_s)
      return true if held.include?('admin')

      (permissions.map(&:to_s) - held - initial).empty?
    end
  end
end
