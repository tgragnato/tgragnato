# frozen_string_literal: true

require "date"
require "kramdown"
require "kramdown-parser-gfm"
require_relative "../_plugins/escape_preformatted_html"
require_relative "site"

class PostAudit
  REQUIRED_FIELDS = %w[title title_marker description layout lang].freeze

  def initialize(root)
    @root = File.expand_path(root)
    @global_prefetch = YAML.safe_load_file(File.join(@root, "_data", "prefetch.yml"))
    raise ArgumentError, "Global prefetch must be an array" unless @global_prefetch.is_a?(Array)

    @global_prefetch = @global_prefetch.map { |domain| domain.to_s.downcase }.to_set
    @site_host = URI.parse(YAML.safe_load_file(File.join(@root, "_config.yml")).fetch("url")).host.downcase
  end

  def findings
    Dir.glob(File.join(@root, "_posts", "**", "*.{md,markdown}")).sort.flat_map do |path|
      inspect_post(path)
    end
  end

  private

  def inspect_post(path)
    page = Pathname.new(path).relative_path_from(Pathname.new(@root)).to_s
    findings = []
    add = ->(message) { findings << SiteAudit::Finding.new(category: :post, page: page, message: message) }
    source = File.read(path, encoding: "UTF-8")
    front_matter = source.match(/\A(?:\uFEFF)?---[ \t]*\r?\n(.*?)^---[ \t]*(?:\r?\n|\z)/m)
    unless front_matter
      add.call("Missing front matter")
      return findings
    end

    begin
      data = YAML.safe_load(front_matter[1], permitted_classes: [Date, Time], aliases: true)
    rescue Psych::Exception => e
      raise ArgumentError, "#{page}: invalid front matter: #{e.message}"
    end
    raise ArgumentError, "#{page}: front matter must be a mapping" unless data.is_a?(Hash)

    REQUIRED_FIELDS.each do |field|
      value = data[field]
      present = value.is_a?(Numeric) || (value.is_a?(String) && !value.strip.empty?)
      add.call("Missing front matter field: #{field}") unless present
    end

    content = PreformattedHtml.escape(source[front_matter.end(0)..])
    markdown = Kramdown::Document.new(content, input: "GFM", syntax_highlighter: nil)
    markdown.warnings.each { |warning| add.call("Markdown parsing warning: #{warning}") }
    document = Nokogiri::HTML5.fragment(markdown.to_html, max_tree_depth: -1)
    check_images(document, data, add)
    check_prefetch(document, data, add)
    findings.uniq
  end

  def check_images(document, data, add)
    images = data.fetch("images", [])
    unless images.is_a?(Array)
      add.call("Front matter images must be a list")
      return
    end

    locations = Set.new
    images.each_with_index do |image, index|
      unless image.is_a?(Hash)
        add.call("Image entry #{index + 1} must contain loc and caption")
        next
      end
      %w[loc caption].each do |field|
        value = image[field]
        add.call("Image entry #{index + 1} missing #{field}") unless value.is_a?(String) && !value.strip.empty?
      end
      locations.add(URI::DEFAULT_PARSER.unescape(image["loc"].strip)) if image["loc"].is_a?(String)
    end

    document.css("img[src]").each do |image|
      src = image["src"].strip
      next if src.empty? || locations.include?(URI::DEFAULT_PARSER.unescape(src))

      add.call("Image missing from front matter: #{src}")
    end
  end

  def check_prefetch(document, data, add)
    prefetch = data.fetch("prefetch", [])
    unless prefetch.is_a?(Array)
      add.call("Front matter prefetch must be a list")
      return
    end

    domains = prefetch.filter_map do |domain|
      unless domain.is_a?(String) && !domain.strip.empty?
        add.call("Prefetch entries must be nonempty domains")
        next
      end
      domain.strip.downcase
    end.to_set
    (domains & @global_prefetch).sort.each { |domain| add.call("Prefetch domain already configured globally: #{domain}") }

    document.css("a[href]").each do |link|
      href = link["href"].strip
      begin
        url = URI.parse(href)
      rescue URI::InvalidURIError
        add.call("Invalid link URL: #{href}")
        next
      end
      next unless url.host && (url.scheme.nil? || %w[http https].include?(url.scheme.downcase))

      host = url.host.downcase
      next if host == @site_host || @global_prefetch.include?(host) || domains.include?(host)

      add.call("Link domain missing from prefetch: #{host}")
    end
  end
end
