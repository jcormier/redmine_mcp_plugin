# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

class SettingsPageTest < Redmine::ControllerTest
  tests SettingsController

  def setup
    User.current = nil
    @request.session[:user_id] = 1
    # Where config/configuration.yml turns sudo mode on, the page would
    # otherwise be the password prompt.
    @request.session[:sudo_timestamp] = Time.now.to_i
  end

  def teardown
    Setting.clear_cache
  end

  # Saving the page stores what it shows, so it must show the mode in force.
  def test_read_only_checkbox_shows_the_effective_mode
    { {} => true, { 'read_only' => '1' } => true, { 'read_only' => '0' } => false }.each do |stored, checked|
      Setting.plugin_redmine_mcp = { 'enabled' => '1' }.merge(stored)
      get :plugin, params: { id: 'redmine_mcp' }

      assert_response :success
      assert_select 'input#settings_read_only[checked]', checked ? 1 : 0, stored.inspect
    end
  end
end
