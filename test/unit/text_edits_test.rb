# frozen_string_literal: true

require File.expand_path('../test_helper', __dir__)

class RedmineMcpTextEditsTest < ActiveSupport::TestCase
  TE = RedmineMcp::TextEdits

  def edit(find, replace, all: nil)
    { 'find' => find, 'replace' => replace, 'replace_all' => all }.compact
  end

  def test_applies_edits_in_order
    assert_equal 'one 2 three', TE.apply('one two three', [edit('two', 'TWO'), edit('TWO', '2')], what: 'text')
  end

  def test_find_must_occur
    error = assert_raises(RedmineMcp::ToolError) { TE.apply('abc', [edit('x', 'y')], what: 'text') }
    assert_match(/text edit 1: the find text does not occur/, error.message)
  end

  def test_find_must_be_unique_unless_replace_all
    error = assert_raises(RedmineMcp::ToolError) { TE.apply('a b a', [edit('a', 'c')], what: 'text') }
    assert_match(/occurs 2 times/, error.message)

    assert_equal 'c b c', TE.apply('a b a', [edit('a', 'c', all: true)], what: 'text')
  end

  def test_a_later_failure_names_its_edit
    error = assert_raises(RedmineMcp::ToolError) do
      TE.apply('abc', [edit('a', 'x'), edit('nope', 'y')], what: 'description')
    end
    assert_match(/description edit 2/, error.message)
  end

  def test_line_breaks_in_find_match_stored_crlf_and_the_replacement_follows_the_text
    stored = "h1. Title\r\n\r\nFirst line\r\nSecond line\r\n"

    result = TE.apply(stored, [edit("First line\nSecond line", "Only\nline")], what: 'text')

    assert_equal "h1. Title\r\n\r\nOnly\r\nline\r\n", result
  end

  def test_lf_text_stays_lf
    assert_equal "a\nx\ny\n", TE.apply("a\nb\n", [edit('b', "x\r\ny")], what: 'text')
  end

  def test_replacement_and_find_are_literal
    assert_equal 'cost \\1 & \\0', TE.apply('cost (a.c)', [edit('(a.c)', '\\1 & \\0')], what: 'text')
    assert_raises(RedmineMcp::ToolError) { TE.apply('abc', [edit('a.c', 'x')], what: 'text') }
  end

  def test_empty_replace_deletes
    assert_equal 'ac', TE.apply('abc', [edit('b', '')], what: 'text')
  end

  def test_refuses_no_edits_too_many_an_empty_find_and_a_no_op
    assert_raises(RedmineMcp::ToolError) { TE.apply('abc', [], what: 'text') }
    assert_raises(RedmineMcp::ToolError) { TE.apply('abc', [edit('a', 'b')] * (TE::MAX_PER_CALL + 1), what: 'text') }
    assert_raises(RedmineMcp::ToolError) { TE.apply('abc', [edit('', 'b')], what: 'text') }
    error = assert_raises(RedmineMcp::ToolError) { TE.apply('abc', [edit('b', 'b')], what: 'text') }
    assert_match(/change nothing/, error.message)
  end
end
