# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

# The plugin adds Doorkeeper's "Confidential" checkbox to Redmine's OAuth
# application form. These tests fail if a Redmine upgrade changes the form so
# that the Deface override no longer finds its insertion point.
class OauthApplicationFormTest < Redmine::IntegrationTest
  FIELD = 'doorkeeper_application[confidential]'
  REDIRECT_URI = 'http://localhost:7765/callback'

  def setup
    super
    Setting.rest_api_enabled = '1'
    log_user('admin', 'admin')
  end

  def teardown
    Setting.clear_cache
  end

  def application_params(name, confidential)
    { doorkeeper_application: { name: name, redirect_uri: REDIRECT_URI,
                                confidential: confidential, scopes: ['view_issues', ''] } }
  end

  def test_override_is_registered_for_the_application_form
    overrides = Deface::Override.all[RedmineMcp::OauthApplicationForm::VIRTUAL_PATH.to_sym] || {}

    assert overrides.key?(RedmineMcp::OauthApplicationForm::OVERRIDE_NAME.parameterize),
           'the confidential-checkbox override should be registered'
  end

  def test_new_form_shows_one_checked_confidential_checkbox_outside_the_scope_list
    get '/oauth/applications/new'

    assert_response :success
    assert_select 'input[type=checkbox][name=?]', FIELD, 1
    assert_select 'input[type=checkbox][name=?][checked=checked]', FIELD, 1
    assert_select 'input[type=hidden][name=?][value="0"]', FIELD, 1
    assert_select '#scopes input[name=?]', FIELD, 0
  end

  def test_unchecked_box_creates_a_public_application
    post '/oauth/applications', params: application_params('public client', '0')

    app = Doorkeeper::Application.find_by(name: 'public client')
    assert_not_nil app, "application was not created (status #{response.status})"
    assert_not app.confidential?
  end

  def test_checked_box_creates_a_confidential_application
    post '/oauth/applications', params: application_params('secret client', '1')

    app = Doorkeeper::Application.find_by(name: 'secret client')
    assert_not_nil app, "application was not created (status #{response.status})"
    assert app.confidential?
  end

  def test_edit_form_shows_and_updates_the_stored_value
    app = Doorkeeper::Application.create!(name: 'flip', redirect_uri: REDIRECT_URI,
                                          scopes: 'view_issues', confidential: true)

    get "/oauth/applications/#{app.id}/edit"
    assert_response :success
    assert_select 'input[type=checkbox][name=?][checked=checked]', FIELD, 1

    patch "/oauth/applications/#{app.id}", params: application_params('flip', '0')
    assert_not app.reload.confidential?

    get "/oauth/applications/#{app.id}/edit"
    assert_select 'input[type=checkbox][name=?]', FIELD, 1
    assert_select 'input[type=checkbox][name=?][checked=checked]', FIELD, 0
  end
end
