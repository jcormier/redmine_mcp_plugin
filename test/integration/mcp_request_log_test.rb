# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# What Rails writes to the request log for POST /mcp. Its log subscriber prints
# the params of the start_processing notification, so the tests read that
# payload. The line is written before the request is authenticated, which is why
# no test here signs in.
class RedmineMcpRequestLogTest < Redmine::IntegrationTest
  def test_long_tool_argument_text_is_cut_to_its_first_20_characters
    logged = logged_mcp_parameters(
      rpc('tools/call', name: 'add_issue_note', arguments: { id: 1, notes: 'A private note about the Acme order' })
    )

    assert_equal 'A private note about... (35 chars)', logged.dig('params', 'arguments', 'notes')
  end

  def test_short_text_numbers_and_flags_are_logged_as_sent
    arguments = { 'id' => 1, 'project' => 'ecookbook', 'subject' => 'Exactly 20 chars ok!', 'private' => true }
    logged = logged_mcp_parameters(rpc('tools/call', name: 'update_issue', arguments: arguments))

    assert_equal arguments, logged.dig('params', 'arguments')
  end

  def test_method_and_tool_name_are_logged_whole
    logged = logged_mcp_parameters(rpc('tools/call', name: 'upload_attachment_content', arguments: {}))

    assert_equal 'tools/call', logged['method']
    assert_equal 'upload_attachment_content', logged.dig('params', 'name')
  end

  def test_file_content_is_cut
    content = Base64.strict_encode64('Quarterly numbers for the board')
    logged = logged_mcp_parameters(
      rpc('tools/call', name: 'upload_attachment_content', arguments: { filename: 'report.txt', content_base64: content })
    )

    assert_equal "#{content[0, 20]}... (#{content.length} chars)", logged.dig('params', 'arguments', 'content_base64')
  end

  def test_text_inside_structured_arguments_is_cut
    logged = logged_mcp_parameters(
      rpc('tools/call', name: 'create_issue',
                        arguments: { custom_fields: { 'Customer' => 'Acme Corporation of Syracuse' },
                                     uploads: [{ description: 'Signed quote from the customer' }],
                                     watchers: ['a-login-longer-than-twenty'] })
    )

    assert_equal(
      { 'custom_fields' => { 'Customer' => 'Acme Corporation of ... (28 chars)' },
        'uploads' => [{ 'description' => 'Signed quote from th... (30 chars)' }],
        'watchers' => ['a-login-longer-than-... (26 chars)'] },
      logged.dig('params', 'arguments')
    )
  end

  def test_prompt_argument_text_is_cut
    logged = logged_mcp_parameters(
      rpc('prompts/get', name: 'qa_ticket_history_report', arguments: { request: 'Changelog for the Acme release' })
    )

    assert_equal 'qa_ticket_history_report', logged.dig('params', 'name')
    assert_equal 'Changelog for the Ac... (30 chars)', logged.dig('params', 'arguments', 'request')
  end

  def test_resource_uri_is_logged_whole
    logged = logged_mcp_parameters(rpc('resources/read', uri: 'redmine://attachments/12345'))

    assert_equal 'redmine://attachments/12345', logged.dig('params', 'uri')
  end

  # The endpoint refuses a batch, but Rails logs it first.
  def test_argument_text_in_a_batch_is_cut
    logged = logged_mcp_parameters(
      [JSON.parse(rpc('tools/call', name: 'add_issue_note', arguments: { notes: 'A private note about the Acme order' }))].to_json
    )

    assert_equal ['A private note about... (35 chars)'],
                 logged['_json'].map { |message| message.dig('params', 'arguments', 'notes') }
  end

  def test_requests_to_the_rest_of_redmine_are_logged_as_before
    logged = logged_parameters { post '/login', params: { username: 'a-login-longer-than-twenty', password: 'secret' } }

    assert_equal 'a-login-longer-than-twenty', logged['username']
  end

  private

  def rpc(method, params)
    { jsonrpc: '2.0', id: 1, method: method, params: params }.to_json
  end

  def logged_mcp_parameters(body)
    logged_parameters { post '/mcp', params: body, headers: { 'CONTENT_TYPE' => 'application/json' } }
  end

  def logged_parameters
    logged = nil
    subscriber = ActiveSupport::Notifications.subscribe('start_processing.action_controller') do |*, payload|
      logged = payload[:params]
    end
    yield
    logged
  ensure
    ActiveSupport::Notifications.unsubscribe(subscriber)
  end
end
