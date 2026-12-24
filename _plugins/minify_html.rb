# frozen_string_literal: true

require "minify_html"

# minify_html can remove whitespace between inline elements in layout containers.
Jekyll::Hooks.register [:pages, :documents], :post_render do |document|
  document.output = minify_html(document.output, {}) if document.output_ext == ".html"
end
