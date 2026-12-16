# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)
require File.expand_path('../../db/migrate/20261007120000_create_doorkeeper_openid_connect_tables', __dir__)

class OpenidConnectTablesMigrationTest < ActiveSupport::TestCase
  # The tables may have existed before this plugin; see the migration.
  def test_reversal_keeps_structures_other_plugins_may_own
    connection = ActiveRecord::Base.connection
    migration = CreateDoorkeeperOpenidConnectTables.new

    ActiveRecord::Migration.suppress_messages do
      migration.exec_migration(connection, :down)
      assert connection.table_exists?(:oauth_openid_requests)
      assert connection.column_exists?(:oauth_applications, :post_logout_redirect_uris)
      assert_nothing_raised { migration.exec_migration(connection, :up) }
    end
  end
end
