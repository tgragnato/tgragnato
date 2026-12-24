# frozen_string_literal: true

require "jekyll"

module PreformattedHtml
  PRE_BLOCK = /(<pre\b[^>]*>)(.*?)(<\/pre\s*>)/im

  def self.escape(content)
    content.gsub(PRE_BLOCK) do
      opening, text, closing = Regexp.last_match.captures
      "#{opening}#{text.gsub("<", "&lt;").gsub(">", "&gt;")}#{closing}"
    end
  end
end

Jekyll::Hooks.register :posts, :pre_render do |post|
  post.content = PreformattedHtml.escape(post.content)
end
