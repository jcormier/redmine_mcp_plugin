# frozen_string_literal: true

module RedmineMcp
  # Resolves the users and groups a caller names as issue watchers.
  #
  # The pool is core's Principal.assignable_watchers (active users and groups
  # the caller can see), and each match must pass Issue#valid_watcher?, the
  # check WatchersController applies: a user who cannot see the issue cannot
  # watch it.
  module Watchers
    SCHEMA = {
      'type' => 'array',
      'description' => 'Users or groups to add as watchers, each by login or full name, or "me". ' \
                       'Requires the add_issue_watchers permission.',
      'items' => { 'type' => 'string' },
      'maxItems' => 50
    }.freeze

    class << self
      def resolve(issue, user, names)
        names.map { |name| find(issue, user, name) }.uniq
      end

      def find(issue, user, name)
        keyword = name.to_s.strip
        raise ToolError, 'A watcher name must not be empty' if keyword.empty?

        principal = keyword.casecmp('me').zero? ? user : match(pool(user), keyword)
        # One message for "no such user", "not visible to you" and "cannot see
        # this issue", so the answer does not confirm hidden users.
        if principal.nil? || !issue.valid_watcher?(principal)
          raise ToolError, "#{keyword.inspect} cannot be added as a watcher of this issue"
        end

        principal
      end

      private

      def pool(user)
        Principal.active.visible(user).where(type: %w[User Group]).to_a
      end

      # Login first, then the display name. Unlike Principal.detect_by_keyword
      # this never matches on email, which would confirm a hidden address.
      def match(principals, keyword)
        by_login = principals.detect { |principal| keyword.casecmp(principal.login.to_s).zero? }
        return by_login if by_login

        named = principals.select { |principal| keyword.casecmp(principal.name.to_s).zero? }
        raise ToolError, "#{keyword.inspect} matches more than one user or group; use the login" if named.size > 1

        named.first
      end
    end
  end
end
