# frozen_string_literal: true

module RedmineMcp
  # Adds Doorkeeper's "Confidential" checkbox to Redmine's OAuth application
  # form (Administration > Applications).
  #
  # Redmine's form omits the field, so every application created there is
  # confidential and must present a client secret at the token endpoint. MCP
  # clients on a user's machine are public clients (PKCE, no secret) and are
  # refused with invalid_client. Doorkeeper's controller already permits the
  # attribute; only the form field is missing.
  #
  # The field is inserted with Deface rather than by shipping a copy of the
  # host template, so later changes to Redmine's form are kept.
  module OauthApplicationForm
    VIRTUAL_PATH = 'doorkeeper/applications/_form'
    OVERRIDE_NAME = 'redmine_mcp_confidential_checkbox'
    # The first box of the form holds name and redirect URI; the scopes box
    # carries an id, which keeps the checkbox out of the scope list.
    SELECTOR = 'div.box.tabular:not(#scopes)'
    PARTIAL = 'doorkeeper/applications/redmine_mcp_confidential'

    # Deface drops every registered override at the start of each to_prepare
    # pass and reloads only those under a railtie's app/overrides, which a
    # Redmine plugin is not. Call this on every prepare pass after Deface's own
    # block has run; init.rb does, because Redmine evaluates it there.
    def self.install!
      Deface::Override.new(
        virtual_path: VIRTUAL_PATH,
        name: OVERRIDE_NAME,
        insert_bottom: SELECTOR,
        partial: PARTIAL
      )
    end
  end
end
