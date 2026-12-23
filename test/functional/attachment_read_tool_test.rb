# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# get_attachment: the content of an attached file as a tool result, for clients
# whose model cannot read the attachment resource on its own.
class AttachmentReadToolTest < Redmine::ControllerTest
  tests McpController
  fixtures :projects, :users, :email_addresses, :roles, :members, :member_roles, :enabled_modules,
           :issues, :issue_statuses, :trackers, :enumerations, :attachments,
           :wikis, :wiki_pages, :wiki_contents, :documents

  JSMITH = 2      # Manager of ecookbook
  OUTSIDER = 8    # not a member of ecookbook

  SOURCE = 4      # source.rb on issue 2, stored as application/x-ruby
  LATIN1_DIFF = 5 # changeset_iso8859-1.diff on issue 3
  UTF8_DIFF = 14  # changeset_utf8.diff on issue 3
  ZIP = 6         # archive.zip on issue 3
  PNG = 16        # testfile.png on issue 14
  WIKI_PDF = 23   # ecookbook-gantt.pdf on a wiki page of ecookbook
  DOCUMENT = 2    # document.txt on document 1 of ecookbook; the fixtures ship no file

  def setup
    Setting.rest_api_enabled = '1'
    Setting.plugin_redmine_mcp = RedmineMcp::Settings::DEFAULTS.merge('enabled' => '1', 'read_only' => '1')
    Setting.clear_cache
    set_fixtures_attachments_directory
    User.current = nil
  end

  def teardown
    Setting.clear_cache
    User.current = nil
  end

  # --- text -------------------------------------------------------------------

  def test_a_text_file_is_returned_as_text_with_its_metadata
    file = succeed(SOURCE)

    assert_equal 'text', file['kind']
    assert_equal fixture_bytes(SOURCE).force_encoding('UTF-8'), file['text']
    assert_equal [0, 174, 174, false], file.values_at('offset', 'returned', 'total_chars', 'has_more')
    assert_equal 'source.rb', file['filename']
    assert_equal({ 'type' => 'Issue', 'id' => 2 }, file['attached_to'])
    assert_equal 'redmine://attachments/4', file['resource_uri']
    assert_match %r{/attachments/download/4/source\.rb\z}, file['human_download_url']
  end

  def test_offset_and_limit_return_part_of_a_text_counted_in_characters
    whole = fixture_bytes(UTF8_DIFF).force_encoding('UTF-8')
    assert_operator whole.length, :<, whole.bytesize, 'the fixture must hold multi-byte characters'

    file = succeed(UTF8_DIFF, 'offset' => 10, 'limit' => 200)

    assert_equal whole[10, 200], file['text']
    assert_equal [10, 200, whole.length, true], file.values_at('offset', 'returned', 'total_chars', 'has_more')
  end

  def test_an_offset_past_the_end_returns_no_text
    file = succeed(SOURCE, 'offset' => 5000)

    assert_equal '', file['text']
    assert_equal [5000, 0, 174, false], file.values_at('offset', 'returned', 'total_chars', 'has_more')
  end

  def test_a_text_file_in_another_encoding_is_converted_as_redmine_displays_it
    with_settings repositories_encodings: 'UTF-8,ISO-8859-1' do
      file = succeed(LATIN1_DIFF)

      assert_equal 'text', file['kind']
      assert_equal fixture_bytes(LATIN1_DIFF).force_encoding('ISO-8859-1').encode('UTF-8'), file['text']
    end
  end

  # --- images and other files ---------------------------------------------------

  def test_an_image_is_returned_as_an_image_block_and_not_in_the_json
    file = succeed(PNG)

    assert_equal 'image', file['kind']
    assert_not file.key?('text')
    image = result_blocks('image')
    assert_equal 1, image.size
    assert_equal 'image/png', image.first['mimeType']
    assert_equal Base64.strict_encode64(fixture_bytes(PNG)), image.first['data']
    assert_not_includes json_body['result']['content'].first['text'], image.first['data'][0, 40]
  end

  def test_an_image_above_the_image_limit_is_not_sent
    Attachment.find(PNG).update_column(:filesize, RedmineMcp::Tools::GetAttachment::MAX_IMAGE_BYTES + 1)

    file = succeed(PNG)

    assert_equal 'none', file['kind']
    assert_match(/too large/, file['note'])
    assert_empty result_blocks('image')
  end

  def test_a_file_that_is_neither_text_nor_an_image_returns_its_metadata_and_a_download_link
    file = succeed(ZIP)

    assert_equal 'none', file['kind']
    assert_not file.key?('text')
    assert_match(/not text or an image/, file['note'])
    assert_match %r{/attachments/download/6/archive\.zip\z}, file['human_download_url']
    assert_empty result_blocks('image')
  end

  # --- who may read ---------------------------------------------------------------

  def test_a_file_the_caller_may_not_see_is_answered_like_one_that_does_not_exist
    Project.find(1).update_column(:is_public, false)

    hidden = refuse(/No visible attachment/, SOURCE, user: OUTSIDER)
    absent = refuse(/No visible attachment/, 999_999, user: OUTSIDER)

    assert_equal absent.sub('999999', '4'), hidden
  end

  def test_an_upload_that_is_not_attached_yet_is_not_readable_even_by_its_uploader
    Attachment.find(SOURCE).update_columns(container_id: nil, container_type: nil)

    refuse(/No visible attachment/, SOURCE)
  end

  def test_a_wiki_page_file_follows_the_wiki_permission
    assert_equal 'none', succeed(WIKI_PDF)['kind']

    Role.find(1).remove_permission!(:view_wiki_pages)

    refuse(/No visible attachment/, WIKI_PDF)
  end

  def test_a_file_above_the_size_limit_is_refused_with_its_download_link
    Attachment.find(SOURCE).update_column(:filesize, RedmineMcp::Resources::MAX_READ_BYTES + 1)

    refuse(%r{/attachments/download/4/source\.rb}, SOURCE)
  end

  # --- OAuth scopes ---------------------------------------------------------------

  def test_an_oauth_token_reads_with_the_scope_of_what_the_file_is_attached_to
    call_tool(SOURCE, oauth: 'view_project view_issues')

    assert_response :success
    assert_equal 'text', json_body['result']['structuredContent']['kind']
  end

  def test_an_oauth_token_without_that_scope_is_challenged_for_it
    call_tool(SOURCE, oauth: 'view_project')

    assert_response :forbidden
    assert_match(/insufficient_scope/, response.headers['WWW-Authenticate'])
    assert_match(/scope="[^"]*\bview_issues\b/, response.headers['WWW-Authenticate'])
  end

  def test_a_document_file_needs_view_documents_from_an_oauth_token
    Attachment.find(DOCUMENT).update_columns(disk_directory: '2006/07', disk_filename: '060719210727_source.rb')

    call_tool(DOCUMENT, oauth: 'view_project view_issues')
    assert_response :forbidden
    assert_match(/scope="[^"]*\bview_documents\b/, response.headers['WWW-Authenticate'])

    call_tool(DOCUMENT, oauth: 'view_project view_issues view_documents')
    assert_response :success
    assert_equal 'text', json_body['result']['structuredContent']['kind']
  end

  def test_an_oauth_token_is_not_challenged_for_a_file_its_user_cannot_see
    Project.find(1).update_column(:is_public, false)

    call_tool(SOURCE, user: OUTSIDER, oauth: 'view_project')

    assert_response :success
    assert_nil response.headers['WWW-Authenticate']
    assert json_body.dig('result', 'isError')
    assert_match(/No visible attachment/, json_body['result']['content'].first['text'])
  end

  # --- discovery ------------------------------------------------------------------

  def test_it_is_listed_in_read_only_mode_as_a_read_only_tool
    @request.headers.merge!('Authorization' => nil, 'X-Redmine-API-Key' => User.find(JSMITH).api_key)
    post :handle, body: { jsonrpc: '2.0', id: 1, method: 'tools/list' }.to_json

    tool = json_body['result']['tools'].find { |entry| entry['name'] == 'get_attachment' }
    assert tool, 'get_attachment is not listed'
    assert tool['annotations']['readOnlyHint']
    assert_equal %w[attachment_id], tool['inputSchema']['required']
  end

  private

  def fixture_bytes(attachment_id)
    File.binread(Attachment.find(attachment_id).diskfile)
  end

  def oauth_headers(user, scopes)
    application = Doorkeeper::Application.create!(
      name: 'Attachment read test', redirect_uri: 'https://client.example/callback', scopes: scopes
    )
    token = Doorkeeper::AccessToken.create!(
      application_id: application.id, resource_owner_id: user, scopes: scopes, expires_in: 7200
    )
    { 'Authorization' => "Bearer #{token.plaintext_token}" }
  end

  def call_tool(attachment_id, arguments = {}, user: JSMITH, oauth: nil)
    @request.headers.merge!('Authorization' => nil, 'X-Redmine-API-Key' => nil)
    @request.headers.merge!(oauth ? oauth_headers(user, oauth) : { 'X-Redmine-API-Key' => User.find(user).api_key })
    post :handle, body: { jsonrpc: '2.0', id: 1, method: 'tools/call',
                          params: { 'name' => 'get_attachment',
                                    'arguments' => { 'attachment_id' => attachment_id }.merge(arguments) } }.to_json
  end

  def succeed(attachment_id, arguments = {})
    call_tool(attachment_id, arguments)
    assert_response :success
    assert json_body['result'], response.body[0, 300]
    assert_not json_body['result']['isError'], json_body['result']['content'].first['text']
    json_body['result']['structuredContent']
  end

  # Returns the refusal text.
  def refuse(message, attachment_id, user: JSMITH)
    call_tool(attachment_id, {}, user: user)
    assert_response :success
    assert json_body.dig('result', 'isError'), "expected a tool error, got #{response.body[0, 300]}"
    text = json_body['result']['content'].first['text']
    assert_match message, text
    text
  end

  def result_blocks(type)
    json_body['result']['content'].select { |block| block['type'] == type }
  end

  def json_body = JSON.parse(response.body)
end
