# frozen_string_literal: true

module RedmineMcp
  # Find-and-replace edits on a stored text, so a small change to a long issue
  # description or wiki page does not need the whole text sent back. An edit
  # applies only where its +find+ text occurs exactly once (or everywhere, with
  # replace_all), which also catches a text that changed since it was read. All
  # edits of a call apply, in order, or none does.
  module TextEdits
    MAX_PER_CALL = 50

    SCHEMA = {
      'type' => 'array',
      'minItems' => 1,
      'maxItems' => MAX_PER_CALL,
      'description' => 'Find-and-replace edits, applied in order to the current text; none is applied if ' \
                       'any fails. find must match the stored text exactly (whitespace included) and ' \
                       'exactly once unless replace_all is set. Use this for a small change instead of ' \
                       'resending the whole text.',
      'items' => {
        'type' => 'object',
        'properties' => {
          'find' => { 'type' => 'string', 'minLength' => 1,
                      'description' => 'Text to replace. Include enough surrounding text to make it unique.' },
          'replace' => { 'type' => 'string', 'description' => 'Replacement text. Empty deletes the match.' },
          'replace_all' => { 'type' => 'boolean',
                             'description' => 'Replace every occurrence. Defaults to false.' }
        },
        'required' => %w[find replace],
        'additionalProperties' => false
      }
    }.freeze

    module_function

    # Returns the edited text. +what+ names the text in error messages.
    def apply(text, edits, what:)
      edits = Array(edits)
      raise ToolError, "#{what}: give at least one edit" if edits.empty?
      raise ToolError, "#{what}: at most #{MAX_PER_CALL} edits per call" if edits.size > MAX_PER_CALL

      original = text.to_s
      crlf = original.include?("\r\n")
      result = edits.each_with_index.inject(original) do |current, (edit, index)|
        apply_one(current, edit, crlf, "#{what} edit #{index + 1}")
      end
      raise ToolError, "#{what}: the edits change nothing" if result == original

      result
    end

    def apply_one(text, edit, crlf, label)
      find = edit['find'].to_s
      raise ToolError, "#{label}: find must not be empty" if find.empty?

      pattern = pattern_for(find)
      count = text.scan(pattern).size
      raise ToolError, "#{label}: the find text does not occur in the current text. Read it again" if count.zero?
      if count > 1 && edit['replace_all'] != true
        raise ToolError, "#{label}: the find text occurs #{count} times. Add surrounding text to make it " \
                         'unique, or set replace_all'
      end

      replacement = edit['replace'].to_s.gsub("\r\n", "\n")
      replacement = replacement.gsub("\n", "\r\n") if crlf
      # The block form keeps backslashes in the replacement literal.
      text.gsub(pattern) { replacement }
    end

    # Redmine stores what the browser sent, usually CRLF line breaks, while a
    # model writes LF. A line break in +find+ matches either.
    def pattern_for(find)
      Regexp.new(find.gsub("\r\n", "\n").split("\n", -1).map { |line| Regexp.escape(line) }.join('\r?\n'))
    end
  end
end
