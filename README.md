# Redmine MCP

Connect MCP clients to the projects, issues, wikis, and users already managed by
Redmine. The plugin runs inside the Redmine process and exposes a Streamable HTTP
endpoint at `POST /mcp`; it uses Redmine's own users, authentication, permissions,
visibility rules, settings, and database instead of creating a parallel service.

Every tool runs as the authenticated Redmine user. Redmine permissions and record
visibility limit what that user can access, and OAuth2 scopes can narrow access
further. The endpoint is disabled after installation and, once enabled, starts in
read-only mode.

This is a fork of [serenysoft/redmine_mcp](https://github.com/serenysoft/redmine_mcp);
see [Differences from the original project](#differences-from-the-original-project).

## Quickstart

### 1. Install the plugin

Redmine 6.1 or later is required. From the root of a compatible Redmine checkout,
place this repository at `plugins/redmine_mcp`, install dependencies, and
run the required plugin migration:

```sh
git clone https://github.com/muzsij/redmine_mcp_plugin.git plugins/redmine_mcp
bundle install
bin/rails redmine:plugins:migrate NAME=redmine_mcp RAILS_ENV=production
```

Restart the Redmine application using the procedure for your deployment. Redmine
supplies the supported Ruby, Rails, database, and application-server environment;
this plugin is not a standalone Rails application.

When upgrading from `redmine_mcp_plugin`, rename its installation directory to
`plugins/redmine_mcp` before running the migration with `NAME=redmine_mcp`. Keep
only that directory installed. The migration transfers existing plugin settings
to the new identifier without overwriting settings already saved under it.
Previous migration records remain in the database; the guarded OAuth migration
can safely run again under the new plugin identifier. The MCP endpoint stays `/mcp`.

### 2. Enable and configure the endpoint

For the shortest first connection, use a Redmine API key:

1. In **Administration > Settings > API**, enable the REST web service.
2. In **Administration > Plugins > Redmine MCP > Configure**, enable the
   MCP endpoint. Leave **REST API key** and **Read-only mode** enabled.
3. Save the settings, then copy an active Redmine user's API access key from that
   user's **My account** page.

The REST API setting is also required for OAuth2 and HTTP Basic authentication.
Session-cookie authentication does not depend on it.

### 3. Configure an MCP client

Point the client at the Redmine base URL followed by `/mcp` and send the user's API
key in `X-Redmine-API-Key`. A typical HTTP MCP configuration looks like this:

```json
{
  "mcpServers": {
    "redmine": {
      "type": "http",
      "url": "https://redmine.example.com/mcp",
      "headers": {
        "X-Redmine-API-Key": "YOUR_API_KEY"
      }
    }
  }
}
```

Configuration keys vary by client. If the client manages OAuth2 authorization,
omit the API-key header and use the OAuth flow described under
[Authentication](#authentication).

### 4. Verify the connection

Call the read-only `whoami` tool directly to confirm the endpoint, credentials,
and effective server mode:

```sh
curl --fail-with-body https://redmine.example.com/mcp \
  --header 'Content-Type: application/json' \
  --header 'Accept: application/json, text/event-stream' \
  --header 'MCP-Protocol-Version: 2026-07-28' \
  --header 'Mcp-Method: tools/call' \
  --header 'Mcp-Name: whoami' \
  --header 'X-Redmine-API-Key: YOUR_API_KEY' \
  --data '{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"whoami","arguments":{},"_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{},"io.modelcontextprotocol/clientInfo":{"name":"curl","version":"1.0"}}}}'
```

A successful JSON-RPC response contains `result.structuredContent` with the
Redmine user's identity, `authentication_mode` set to `api_key`, and
`read_only_server` set to `true`. The configured MCP client can now discover the
other tools with `tools/list`.

## Authentication

Authentication modes are independently configurable under **Administration >
Plugins > Redmine MCP**.

| Mode | Default | Client credential and access |
|---|---:|---|
| OAuth2 | On | Send `Authorization: Bearer TOKEN`. Redmine issues per-user tokens whose scopes can narrow the user's permissions. |
| API key | On | Send `X-Redmine-API-Key: KEY`. The key carries the user's full permissions without OAuth scope narrowing. |
| HTTP Basic | Off | Send a username and password, or an API key as the username. Accounts with two-factor authentication enabled cannot use this mode. |
| Session cookie | Off | Reuse a logged-in browser session. Intended for browser-based clients and protected by the endpoint's Origin check. |

OAuth2 clients can be registered under **Administration > Applications**. The
plugin adds a **Confidential** checkbox to that form: leave it checked for a
client that keeps a secret, and uncheck it for a public client that signs in
with PKCE only, such as Claude Code with a pre-registered client ID. The
plugin publishes protected-resource and authorization-server metadata at:

```text
/.well-known/oauth-protected-resource
/.well-known/oauth-protected-resource/mcp
/.well-known/oauth-authorization-server
```

The protected-resource metadata and the `/mcp` authentication challenge advertise
the scopes for an initial client handshake. In read-only mode these are the read
bootstrap scopes
`view_issues view_project view_wiki_pages view_issue_watchers view_time_entries
view_private_notes`. With read-only mode off they also include the write scopes
ticked under **Additional scopes requested at sign-in** on the settings page (by default
`add_issues edit_issues manage_issue_relations add_issue_watchers
add_issue_notes manage_versions edit_wiki_pages log_time edit_own_time_entries
manage_subtasks set_notes_private`). That list is a setting, not derived from the
installed tools: a plugin update or another plugin's tool never adds a scope to
sign-in, because one scope an OAuth application does not allow fails every sign-in
through it with `invalid_scope`. The settings page warns about applications that
lack a ticked scope. Over OAuth, a write tool whose scope is not ticked is hidden,
and refused without a challenge, unless the token already holds the scope.
Write scopes are requested up front
because clients such as Claude do not keep scopes gained
through step-up across reconnects. `admin` and `edit_time_entries` are still
requested only through step-up challenges. Each
challenge is logged as a `[redmine_mcp] insufficient_scope` warning that names the
tool, the required permissions and the token's scopes.

A client registered before this change keeps its narrower registered scopes.
Remove it from the client and reconnect so that it registers again.

Dynamic client registration (RFC 7591) is optional and disabled by default.
Enabling it exposes `POST /oauth/registration` so MCP clients can register
before completing Authorization Code with PKCE. Both public clients
(`token_endpoint_auth_method` `none`) and confidential clients
(`client_secret_basic` or `client_secret_post`, which Claude uses) are accepted.

Authentication is only the first boundary: a tool must also be allowed by the
user's Redmine permissions, OAuth scopes when present, and Redmine's record
visibility rules. See [Plugin architecture](ARCHITECTURE.md) for the request
flow, Origin policy, authorization layers, and other security invariants.

## Tools and write access

The available tool list varies with the authenticated user's access. Read-only
mode is on by default; while it is on, write tools are absent from `tools/list` and
are refused by `tools/call`.

Any single tool can be turned off on the **Tools** tab of the plugin settings
(**Turn this tool off**). A tool that is off is not listed to any client and
cannot be called, whatever the user's permissions and the token's scopes. Tools
are on unless turned off, so a tool added by an upgrade or by another plugin
works without a visit to the settings page.

For OAuth2 callers, `tools/list` reflects Redmine role permissions rather than
the current token's narrower scopes. A role-permitted tool can therefore be
discovered before scope elevation, but `tools/call` still enforces the current
token scopes; tools denied by the user's role remain hidden.

| Capability | Tools | Required Redmine permission |
|---|---|---|
| Identity | `whoami` | None |
| Projects | `list_projects`, `get_project` | `view_project`; the versions and issue categories in `get_project` also require `view_issues` |
| Issues | `search_issues`, `get_issue` (journals can be paged with `journals_limit`, `journals_offset`, `journals_order`, and trimmed to notes with `journals_notes_only`) | `view_issues` |
| Status catalog | `list_statuses` | None |
| Versions | `list_versions` | `view_issues`; time totals also require `view_time_entries` |
| Groups | `get_group` | Filtered by Redmine principal visibility |
| Search everything | `search` (issues, wiki pages, news, documents, changesets, forum messages, projects) | `view_project`, plus the view permission of each kind of content; a kind the caller may not view is left out and `searched_types` says which were searched |
| Wiki pages | `list_wiki_pages`, `get_wiki_page` (optional `version` for an earlier version of the text) | `view_wiki_pages`; `view_wiki_edits` for `version` |
| Read an attached file | `get_attachment` (a text file as text, in parts with `offset` and `limit`; a PNG, JPEG, GIF or WebP image as an image; any other file as metadata and a download link) | The view permission of what the file is attached to: `view_issues`, `view_wiki_pages`, `view_documents`, `view_files`, `view_messages` or `view_news` |
| Metadata | `list_enumerations` | None |
| Users | `list_users` (optional `include_custom_fields`, and a `custom_fields` filter by field id or name) | Filtered by Redmine principal visibility; logins are left out where [redmine_plugin_user_visibility](https://github.com/CriticalLink/redmine_plugin_user_visibility) hides them; a user custom field is used only where Redmine shows it to the caller (marked visible, or the caller is an administrator), and where that plugin is installed another user's custom fields go only to the viewers it shows logins to |
| Project members | `list_project_members` (optional `role`) | `view_project`; members hidden by Redmine principal visibility are left out, and logins follow the same rule as `list_users` |
| Issue custom fields | `list_issue_custom_fields` (pass `project` for a new issue, or `issue_id` for an existing one) | `add_issues`; `edit_issues` for an existing issue |
| Create an issue | `create_issue` (optional `custom_fields`, by id or name; see `list_issue_custom_fields`) | `add_issues`; `watchers` also require `add_issue_watchers`; read-only mode must be disabled |
| Copy an issue | `copy_issue` (same or another project; attached files and subtasks only on request with `copy_attachments`, `copy_subtasks`; optional `link`) | `copy_issues` on the original's project and `add_issues` on the target; the copy starts in the default status; read-only mode must be disabled |
| Update an issue | `update_issue` (optional `custom_fields`, as on `create_issue`) | `edit_issues`; notes also require `add_issue_notes`, private notes `set_notes_private`; read-only mode must be disabled |
| Issue relations | `add_issue_relation`, `remove_issue_relation` | `manage_issue_relations`; read-only mode must be disabled; removal is marked destructive |
| Add a watcher | `add_issue_watcher` | `add_issue_watchers`; the watcher must be able to see the issue; read-only mode must be disabled |
| Checklists (only with the [RedmineUP Checklists](https://www.redmineup.com/pages/plugins/checklists) plugin) | `update_issue_checklists`, `set_checklist_done`; `get_issue` returns `checklists` and `checklist_summary` | `edit_checklists`, `done_checklists`; reading needs `view_checklists`; read-only mode must be disabled for the two tools; `update_issue_checklists` is marked destructive |
| Add an issue note | `add_issue_note` | `add_issue_notes`; private notes also require `set_notes_private`; read-only mode must be disabled |
| Time entries | `list_time_entries` | `view_time_entries`; includes filtered `total_hours` |
| Log time | `create_time_entry` | `log_time`; logs as the caller; read-only mode must be disabled |
| Edit or delete own time | `update_time_entry`, `delete_time_entry` | `edit_own_time_entries` or `edit_time_entries`; read-only mode must be disabled; deletion is marked destructive |
| Change a version | `update_version` (name, description, target date, status, sharing, wiki page; no delete) | `manage_versions` on the version's own project; the same sharing limits as `create_version`; read-only mode must be disabled |
| Create a version | `create_version` | `manage_versions`; `hierarchy` and `tree` sharing require it on the root project, `system` sharing requires an administrator; read-only mode must be disabled |
| Create a wiki page | `create_wiki_page` (optional `parent`: the page it goes under, or `none`) | `edit_wiki_pages`; `rename_wiki_pages` to move a page that already exists; read-only mode must be disabled |
| Upload a file | `create_attachment_upload`, `upload_attachment_content`, `upload_attachment_from_url` | Any permission that allows uploads in Redmine (for example `add_issues`, `edit_issues`, or `add_issue_notes`); read-only mode must be disabled; `upload_attachment_from_url` also requires the administrator setting |

Issue creation and updates accept status, category, target version, parent issue,
start and due date, estimated hours, privacy, and custom fields. On update, `none`
clears the assignee, category, version, parent, dates, and estimate. Setting a parent
also requires `manage_subtasks`, and changing an issue's privacy requires `set_issues_private`
(or `set_own_issues_private` on your own issues). Changing the tracker also requires
`add_issues`, as in Redmine itself. By default OAuth clients are not asked for the
two privacy scopes at sign-in; they are challenged for one when they first need it.
Tick them under **Additional scopes requested at sign-in** to request them up front.
Sharing can offer versions of the same name from several projects. Such a name is
refused as `fixed_version`; pass the `fixed_version_id` from `list_versions` instead.
Redmine's workflow and safe attributes still decide which changes are allowed. A field
the caller may not set is refused with an error, and nothing from that call is saved.

A token that may write but lacks `view_issues` cannot change, relate, comment on, or log
time on an issue, because it may not read it.

`search_issues` matches `query` against subject and description, and with
`search_notes: true` against the notes the caller may read as well, so one query
searches all of an issue's text. Private notes are matched only for callers whose
role and token allow reading them.

`search` is Redmine's own search box: one query across issues, wiki pages, news,
documents, changesets, forum messages and projects, ranked together, each result
with an excerpt around the match and a `url`. It can be limited to a project (with
or without subprojects), to some `types`, to titles, to open issues, and can match
attachment names. OAuth callers get news, documents, forum messages and
changesets only with `view_news`, `view_documents`, `view_messages` and
`view_changesets`, which an administrator can add under **Additional scopes
requested at sign-in**. Search types that other plugins register are not searched.

`search_issues` accepts native Redmine filters through `filters`, including named
assignees/authors, status, dates, custom fields, and native numeric IDs. Conditions
are combined with AND. It searches all statuses by default; use `status: "open"`
or a native status filter to limit the result. Existing top-level filters and
`sort` remain supported and combine with the native filters.
Journal and watcher filters, including the history operators ("has been", "has
never been", "changed from"), use only records visible with the caller's roles
and OAuth scopes; private notes and other users' watches require their
respective read scopes. On Redmine 6.1 the native full-text `any_searchable`
filter is unavailable to an OAuth token without `view_private_notes` when the
caller's roles would grant it, because that version's search cannot apply the
token's narrowing; Redmine 7 narrows the search itself and keeps the filter. Spent-time filters and issue/version totals count only visible
records.

Issue, project, version, and wiki page results carry a `url` that opens the record
in a browser. It is built on the address the client uses to reach `/mcp`, so connect
clients through the address your users open. The server instructions name the same
address.

Tool arguments are validated against their declared schemas. The paginated
tools (`list_projects`, `search_issues`, `list_wiki_pages`, `list_users`, and `list_time_entries`)
support `limit` and `offset`, report pagination metadata, and cap each page at
the configured maximum (100 by default, with an absolute maximum of 1000).

## Editing part of a text

`update_issue` takes `description_edits` and `create_wiki_page` takes
`text_edits`, each a list of `{find, replace, replace_all?}`. They change part of
a long description or page without sending the whole text back. An edit applies
only where `find` occurs exactly once in the stored text, or everywhere with
`replace_all`; otherwise the call fails and nothing is saved, which also catches
a text that changed since it was read. A line break in `find` matches the stored
text whether that uses LF or CRLF.

`create_wiki_page` also takes `expected_version`, the `version` that
`get_wiki_page` returned. If the page has moved on, the call is refused and the
client is told to read the page again.

## Attaching files

Attaching a file to an issue or a wiki page takes two steps, as in Redmine's REST API. First,
store the file as a pending upload and get a token. Then pass the token in the
`uploads` argument of `create_issue`, `update_issue`, `add_issue_note`, or
`create_wiki_page`. Each
upload entry is `{token, filename?, description?, content_type?}`. A call accepts
at most 10 uploads. `add_issue_note` accepts uploads without note text, and
`create_wiki_page` without `text` attaches to an existing page and leaves its text
and history alone. There are
three ways to get a token:

- **`create_attachment_upload`** is for a file in the client's own environment,
  such as Claude Code's machine or a code sandbox. It returns an `upload_url` that
  is valid for 15 minutes. Send the raw bytes there:

  ```sh
  curl --fail --data-binary @report.pdf -H "Content-Type: application/octet-stream" "UPLOAD_URL"
  ```

  The JSON response contains the token. The file never passes through the model.
  The environment must be able to reach Redmine over HTTP; some hosted sandboxes
  cannot.
- **`upload_attachment_from_url`** has the Redmine server download an `https`
  link, such as a pre-signed download link from another connector. Only links
  that work without the user's own credentials can succeed. This tool is off by
  default; see below.
- **`upload_attachment_content`** takes the file as base64 in the tool call. It
  is limited to 64 KiB, because the content passes through the conversation.

Redmine's attachment size limit and its allowed and denied extensions apply to
every path. A token can only be attached by the user who uploaded it. Uploads that
are never attached are removed by Redmine's `redmine:attachments:prune` task.

### Downloads from URLs

The **Attachment uploads** section of the plugin settings controls server-side
downloads:

- **Allow downloads from URLs** turns `upload_attachment_from_url` on. It is off
  by default.
- **Allowed download hosts** is an optional list of host names, one per line. Use
  `*.example.com` to match subdomains. When the list is empty, any host is
  allowed.
- **Allow internal addresses** is off by default. While it is off, URLs that
  resolve to loopback, private, link-local (including cloud metadata), or other
  non-public addresses are refused. Turn it on only if the server must reach
  intranet hosts.

Only `https` is supported. Redirects are followed at most three times, and each
hop is checked against the same rules. Proxy environment variables are not used.

### Checklists

With the RedmineUP Checklists plugin installed, `get_issue` returns the issue's
checklist items and a done/total summary, `update_issue_checklists` adds, edits,
reorders and removes items, and `set_checklist_done` ticks one item. Without that
plugin none of this is offered. The three checklist scopes (`view_checklists`,
`edit_checklists`, `done_checklists`) are listed under **Additional scopes
requested at sign-in** and start unticked: allow them in the OAuth applications,
then tick them. Until a token holds `view_checklists`, `get_issue` leaves the
checklist out.

### Tools from other plugins

Another Redmine plugin can expose its own tools on this endpoint instead of
running a second MCP server. Each tool is a subclass of
`RedmineMcp::Tools::Base`, so it passes through the same discovery,
read-only, permission, and OAuth scope checks as the built-in tools. Register the
classes from that plugin's `init.rb`:

```ruby
if Redmine::Plugin.installed?(:redmine_mcp)
  RedmineMcp::Registry.register(MyPlugin::Tools::DoSomething, plugin: :my_plugin)
end
```

A plugin that Redmine loads before `redmine_mcp` does not see it yet in its
`init.rb`, so the guard is false there. Such a plugin can register from a
listener for Redmine's `after_plugins_loaded` hook, which runs once every
plugin's `init.rb` has.

Registration fails at boot when a class does not inherit `Tools::Base`, reuses a
built-in tool name, or declares a permission this plugin has no OAuth scope tier
for (or one in the wrong tier for a read or write tool). Registering the same
tool name again replaces the earlier class. The settings page's Tools tab shows
which plugin registered each external tool.

A registered write tool's permission is offered under **Additional scopes requested
at sign-in** like the built-in ones, and is requested only once an administrator
ticks it.

## Prompts

The server also exposes user-invoked prompts through `prompts/list` and
`prompts/get`. A prompt renders instruction text the model then carries out with
the read tools above; the prompt itself reads no Redmine records, so prompts are
offered to every authenticated user and cannot widen what the caller may see.

| Prompt | Purpose |
|---|---|
| `generate_changelog` | Produce an Athena-style changelog for the visible issues of one project version filtered by a single tracker. Takes a single optional `request` argument: free text describing the desired changelog (which version, optional tracker, optional format notes). It may be omitted; the skill then asks what you want and resolves scope interactively through the read tools, defaulting to the house Athena format. |
| `qa_ticket_history_report` | Produce a scoped QA ticket-history report with São Paulo business-hour ownership, retest counting, and Dev/QA identification. Takes one optional `request`: free text naming a project/category/version and/or period, plus any format or calendar overrides. It may be omitted; the skill asks only for missing or ambiguous scope, proposes returned/reproved statuses from the real catalog for confirmation, and then uses the read tools. Weekends are excluded, holidays are not accounted for, and an open issue's ongoing owner interval is excluded from totals. |

Both prompts take a single free-text argument. The server offers no prompt-argument
completion capability. Request text is represented losslessly as inert data and is
never dereferenced, so a long body, path, URL, or delimiter-like text in your notes
is accepted rather than refused. The skills are read-only, and every read tool they
name independently enforces the caller's permissions and record visibility.

### Editing the prompts and tool descriptions

**Administration > Plugins > Redmine MCP > Configure** has two tabs of
model-facing text:

* **Prompts**: the text of both prompts, and the server instructions every
  client receives when it connects. The server always adds a sentence naming this
  Redmine's address after them.
* **Tools**: each tool's description and each parameter's description, as
  sent in `tools/list`. Parameter names, types, and required parameters are not
  editable, because every call is validated against them. Clients usually fetch
  the tool list once per connection, so edits apply when they reconnect.

Each field starts with the built-in default. A field left at its default stores
nothing, so it keeps following the default when the plugin is updated; clearing
a field, or **Restore default**, goes back to it.

In a prompt's text, `{{request}}` marks where the caller's `request` goes,
together with the framing that tells the model to treat it as data. A text
without the marker gets that section appended at the end, so an edit cannot
drop the request. Prompt names, titles, descriptions, and arguments are not
editable.

## Requests for missing tools

Set **Where to request missing tools** in the plugin settings to an `http` or
`https` address, typically the new-issue page of a project on the Redmine where
you track this server (it does not have to be this one). The server instructions
then tell the client: when a user asks for something no tool can do, say so,
suggest requesting it at that address, and offer to draft the request. The
client files it itself only if the user agrees and it has a tool that can create
an issue there. Left empty, the instructions say nothing about it.

## Text formatting (Textile or Markdown)

Redmine renders issue descriptions, notes and wiki pages in the text formatting
chosen under Administration > Settings > General, and a model that writes
Markdown into a Textile site leaves unrendered markup behind. The server tells
the model which one applies:

- The server instructions name the site's formatting. That sentence is added
  after the editable instructions, so replacing those does not drop it.
- `get_project` returns `text_formatting` with one value for `issues` and one for
  `wiki`. `get_issue` and `get_wiki_page` return the value for that record.

The values are Redmine's own names: `textile`, `common_mark`, `markdown`. With
the [redmine_per_project_formatting](https://github.com/a-ono/redmine_per_project_formatting)
plugin installed, a project's own choice is reported, including a choice that
covers only some modules (for example Markdown in the wiki and the site's
Textile in issues). The server does not convert text; it stores what it is
given.

## Resources (attachments)

The server declares the `resources` capability for one thing: the bytes of an
attached file. It is application- or user-selected context, not a model-driven
tool. `resources/list` is empty and `resources/templates/list` publishes two
templates:

```
redmine://issues/{issue_id}/attachments/{attachment_id}
redmine://attachments/{attachment_id}
```

The first reads a file through its issue. The second reads any attached file by
its id: one on a wiki page, a document, a project or version file, a news item, a
forum message, or an issue. An upload that is not attached to anything yet cannot
be read.

Call `get_issue` with `include_attachments: true`, or `get_wiki_page`, to discover
concrete attachments: each is returned as metadata (including its `resource_uri`
and a credential-free `human_download_url`) and as a `resource_link` content block
a resource-aware client can select. There is no tool that lists the files of the
other containers, so those are read by an id the user already has, for example
from an attachment link. Fetch the bytes with `resources/read` on the
`resource_uri`. The read runs as the authenticated user and rechecks visibility
every time, with the same rule Redmine's own download uses, so a URI is not a
capability.

Safe UTF-8 text is returned as `text`; every other type, including HTML and SVG,
is returned as a base64 `blob`. One read is capped at 5 MiB; a larger but visible
attachment is refused with a pointer to its `human_download_url`, which a user
already signed in to Redmine can open in a browser. The capability offers no
subscriptions or change notifications.

### Reading a file as a tool

A resource is something the client or its user selects. Where the client gives the
model no way to read one, the model uses `get_attachment` with the attachment's
`id` instead. It follows the same visibility rule and the same 5 MiB limit, and
returns what a model can use:

- **Text** as `text`, 20,000 characters at a time by default (`limit` up to
  100,000, `offset` to continue; `total_chars` and `has_more` say how much is
  left). Whether a file is text is decided from its bytes, so a log or source file
  stored under a binary content type is read too. A file in another encoding that
  Redmine displays as text is converted the way Redmine's own viewer does
  (**Administration > Settings > Files > Attachments and repositories
  encodings**).
- **PNG, JPEG, GIF and WebP images** up to 3 MiB as an image the model can look at.
- **Anything else** (PDF, archives, office files, UTF-16 text) as metadata and the
  `human_download_url` only.

OAuth callers need the scope that lets them view what the file is attached to:
`view_issues`, `view_wiki_pages`, `view_documents`, `view_files` (project and
version files), `view_messages`, or `view_news`. The first two are part of every
sign-in. The other four can be ticked under **Additional scopes requested at
sign-in**, and each OAuth application must allow them first. A token that is too
narrow is challenged to elevate, but only for a file the user's own roles let
them see; anything else is answered as not found.

## Protocol behavior

The server accepts and advertises MCP revisions `2026-07-28`, `2025-11-25`, and
`2025-06-18`. Clients using the newest revision use the stateless
`server/discover` flow; compatibility clients use the `initialize` handshake
with either older revision.

The transport returns one JSON response per authenticated `POST /mcp`. It does not
provide SSE, server-to-client streams, transport sessions, or JSON-RPC batching.
After the endpoint's shared security gates pass, `GET /mcp` and `DELETE /mcp`
return 405. Non-browser clients normally omit `Origin`; every supplied Origin
must match the Redmine base URL or an additional origin configured by an
administrator.

## Development

This repository must be developed and tested as `plugins/redmine_mcp`
inside a compatible Redmine checkout. Run Rails, Rake, Bundler, migration, and
test commands from the Redmine root:

```sh
bundle install
bin/rails redmine:plugins:migrate NAME=redmine_mcp RAILS_ENV=development
bin/rails redmine:plugins:test NAME=redmine_mcp RAILS_ENV=test
RAILS_ENV=test bin/rails test plugins/redmine_mcp/test/unit/mcp_server_test.rb
```

See the [coding agent guide](AGENTS.md) for repository conventions and the
[architecture document](ARCHITECTURE.md) before changing protocol or
security boundaries. Redmine's official [plugin development
tutorial](https://www.redmine.org/projects/redmine/wiki/Plugin_Tutorial) is useful
background, but its examples target older Redmine versions; this repository's
current behavior, tests, and supported Redmine APIs take precedence.

## Differences from the original project

Forked from [serenysoft/redmine_mcp](https://github.com/serenysoft/redmine_mcp) at
commit `346f261`, which in turn builds on
[joaoperfig/redmine_mcp_plugin](https://github.com/joaoperfig/redmine_mcp_plugin).
Changes since then:

- **Attaching files:** `create_issue`, `update_issue`, and `add_issue_note` take an
  `uploads` argument. A file can reach Redmine through a signed, 15-minute upload
  URL from `create_attachment_upload`, so it never passes through the model;
  through a server-side download with `upload_attachment_from_url`, which is off by
  default, `https` only, and refuses internal addresses; or as up to 64 KiB of
  base64 with `upload_attachment_content`. See [Attaching files](#attaching-files).
- **Reading attached files:** `get_attachment` returns a text file or an image to
  the model, for clients where the model cannot read the attachment resource.
  See [Reading a file as a tool](#reading-a-file-as-a-tool).
- **Field changes always reach the history:** `update_issue` always opens a
  journal, so changes made without a note are recorded on the issue.
- **Works with Claude's connectors:** dynamic client registration accepts
  confidential clients (`client_secret_post` and `client_secret_basic`). Because
  Claude does not accumulate step-up grants, the first handshake already requests
  the write and private-note scopes when read-only mode is off. Read tools that
  need a write permission, such as `list_issue_custom_fields`, now get a scope
  challenge instead of a server error. Refused registrations and scope challenges
  are logged with their reason.
- **Tool arguments are cut short in the log:** Redmine's request log records the
  tool and, of each text argument, the first 20 characters and its length, so
  issue text and uploaded file content do not fill `production.log`.
- **OAuth scopes on every read:** `get_issue` notes and spent hours,
  `list_versions` totals, `get_group` members, and the `search_issues` filters for
  notes, note authors, watchers, field history, full text, and spent time follow the
  token's scopes and Redmine's visibility rules. A token without
  `view_private_notes` or `view_issue_watchers` can neither read nor probe that
  data. Redmine's own classes are not patched.
- **Stricter authentication:** an HTTP Basic header with a blank username is
  refused instead of falling back to the browser session. Client registration
  accepts only absolute HTTP(S) redirect URIs without credentials or fragments,
  and plain HTTP only for loopback hosts.
- **Redmine 7 and Ruby 4:** besides Redmine 6.1, the plugin runs on Redmine 7.0
  with Ruby 4.0, where the spent-time filter also accepts durations such as `1:30`.
- **Tested** with the full test suite on Redmine 6.1 (Ruby 3.4) and Redmine 7.0
  (Ruby 4.0), and in production on Redmine 6.1 with claude.ai.

## License

This plugin is distributed under the GNU General Public License version 2 or
later. See [LICENSE](LICENSE).
