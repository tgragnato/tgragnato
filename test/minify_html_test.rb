# frozen_string_literal: true

require "minitest/autorun"
require "jekyll"
require "nokogiri"
require_relative "../_plugins/minify_html"

class MinifyHtmlTest < Minitest::Test
  RenderedDocument = Struct.new(:output_ext, :output)

  def test_minifies_pages_and_documents_without_changing_sensitive_content
    html = <<~HTML
      <!DOCTYPE html>
      <html><body>
        <p>  Hello   world  </p>
        <pre>  &lt;vv&gt;\n  ^  </pre>
        <textarea>  first\n  second  </textarea>
        <script>const text = "a  b";</script>
        <style>pre { white-space: pre; }</style>
      </body></html>
    HTML
    original = Nokogiri::HTML5(html)

    [:pages, :documents].each do |owner|
      document = RenderedDocument.new(".html", html.dup)
      Jekyll::Hooks.trigger(owner, :post_render, document)

      assert_operator document.output.bytesize, :<, html.bytesize
      result = Nokogiri::HTML5(document.output)
      %w[pre textarea script style].each do |tag|
        assert_equal original.at_css(tag).text, result.at_css(tag).text, "#{owner}: #{tag}"
      end
      assert_equal "Hello world", result.at_css("p").text.strip
    end
  end

  def test_does_not_change_non_html_output
    document = RenderedDocument.new(".xml", "<root>  value  </root>")
    Jekyll::Hooks.trigger(:pages, :post_render, document)
    assert_equal "<root>  value  </root>", document.output
  end
end
