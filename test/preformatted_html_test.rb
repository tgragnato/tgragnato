# frozen_string_literal: true

require "minitest/autorun"
require_relative "../_plugins/escape_preformatted_html"

class PreformattedHtmlTest < Minitest::Test
  def test_escapes_angle_brackets_only_inside_pre_blocks
    content = "<details><summary>Input</summary><pre>\n<vv>^<<>\n</pre></details>"

    assert_equal(
      "<details><summary>Input</summary><pre>\n&lt;vv&gt;^&lt;&lt;&gt;\n</pre></details>",
      PreformattedHtml.escape(content)
    )
  end
end
