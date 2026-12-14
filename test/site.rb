# frozen_string_literal: true

require "json"
require "nokogiri"
require "pathname"
require "set"
require "uri"
require "yaml"

class BuiltSite
  attr_reader :root, :baseurl, :origin

  def initialize(root, baseurl: "", origin: YAML.safe_load_file(File.expand_path("../_config.yml", __dir__)).fetch("url"))
    @root = File.expand_path(root)
    raise ArgumentError, "Site directory does not exist: #{@root}" unless File.directory?(@root)

    @baseurl = baseurl.sub(%r{/\z}, "")
    @origin = URI.parse(origin)
    @documents = {}
  end

  def html_files
    @html_files ||= Dir.glob(File.join(root, "**", "*.html")).sort
  end

  def document(path)
    @documents[path] ||= Nokogiri::HTML5(File.read(path), max_tree_depth: -1)
  end

  def immediate_redirect?(path)
    document(path).css("meta[http-equiv]").any? do |meta|
      meta["http-equiv"].strip.casecmp?("refresh") &&
        meta["content"].to_s.match?(/\A\s*0+(?:\.0+)?\s*;\s*url\s*=\s*\S/i)
    end
  end

  def relative_path(path)
    Pathname.new(path).relative_path_from(Pathname.new(root)).to_s
  end

  # Returns nil for external URLs and [path, fragment] for local URLs.
  def resolve(source, reference)
    page_path = "/" + relative_path(source).sub(%r{(?:^|/)index\.html\z}) { |match| match.start_with?("/") ? "/" : "" }
    escaped_path = URI::DEFAULT_PARSER.escape("#{baseurl}#{page_path}")
    base = URI.join(origin.to_s, escaped_path)
    url = URI.join(base.to_s, reference)
    return nil unless %w[http https].include?(url.scheme) && url.host == origin.host
    return nil unless url.port == origin.port || url.port == url.default_port

    path = URI::DEFAULT_PARSER.unescape(url.path)
    if !baseurl.empty?
      return [nil, url.fragment] unless path == baseurl || path.start_with?("#{baseurl}/")

      path = path.delete_prefix(baseurl)
    end
    path = "/" if path.empty?
    candidate = File.expand_path(path.delete_prefix("/"), root)
    return [nil, url.fragment] unless candidate == root || candidate.start_with?("#{root}/")

    candidate = File.join(candidate, "index.html") if File.directory?(candidate)
    [candidate, url.fragment && URI::DEFAULT_PARSER.unescape(url.fragment)]
  end

  def fragment_exists?(path, fragment)
    return true if fragment.nil? || fragment.empty?
    return false unless File.file?(path) && File.extname(path).downcase == ".html"

    @ids ||= {}
    @ids[path] ||= document(path).css("[id], a[name]").each_with_object(Set.new) do |node, ids|
      ids.add(node["id"]) if node["id"]
      ids.add(node["name"]) if node.name == "a" && node["name"]
    end
    @ids[path].include?(fragment)
  end
end

class SiteAudit
  Finding = Struct.new(:category, :page, :message, keyword_init: true) do
    def to_s
      "#{page}: #{message}"
    end
  end

  def initialize(site)
    @site = site
  end

  def findings
    @findings ||= @site.html_files.flat_map { |path| inspect_page(path) }
  end

  private

  def inspect_page(path)
    doc = @site.document(path)
    page = @site.relative_path(path)
    findings = []
    add = ->(category, message) { findings << Finding.new(category: category, page: page, message: message) }

    unless @site.immediate_redirect?(path)
      title = doc.at_css("head title")&.text.to_s.strip
      if !title.empty? && !(50..60).cover?(title.length)
        add.call(:seo, "Title length: #{title.length} characters (recommended: 50-60)")
      end

      description = doc.at_css("meta[name='description']")&.[]("content").to_s.strip
      if !description.empty? && !(110..160).cover?(description.length)
        add.call(:seo, "Meta description length: #{description.length} characters (recommended: 110-160)")
      end
    end

    add.call(:ui, "Missing main landmark") if doc.css("main, [role='main']").empty?
    doc.css("img:not([alt])").each { |node| add.call(:ui, "Image missing alt: #{node['src']}") }
    doc.css("a[href], button").each do |node|
      name = node.text.strip
      name = node["aria-label"].to_s.strip if name.empty?
      name = node.css("img[alt]").map { |img| img["alt"].strip }.join(" ").strip if name.empty?
      next unless name.empty? && node["aria-labelledby"].to_s.strip.empty?

      add.call(:ui, "#{node.name} without an accessible name: #{node['href'] || node.path}")
    end
    previous_level = 0
    doc.css("h1, h2, h3, h4, h5, h6").each do |heading|
      level = heading.name.delete_prefix("h").to_i
      add.call(:ui, "Heading level skips from h#{previous_level} to h#{level}: #{heading.text.strip[0, 100]}") if previous_level.positive? && level > previous_level + 1
      previous_level = level
    end

    references = {
      "a[href], link[href]" => "href",
      "img[src], script[src], source[src], iframe[src], audio[src], video[src]" => "src",
      "video[poster]" => "poster"
    }
    references.each do |selector, attribute|
      doc.css(selector).each do |node|
        check_reference(path, node[attribute], add)
      end
    end
    findings.uniq
  end

  def check_reference(path, value, add)
    reference = value.to_s.strip
    return if reference.empty?

    begin
      resolved = @site.resolve(path, reference)
    rescue URI::InvalidURIError => e
      add.call(:reference, "Invalid URL #{reference.inspect}: #{e.message}")
      return
    end
    return unless resolved

    target, fragment = resolved
    if target.nil? || !File.file?(target)
      add.call(:reference, "Missing local target: #{reference}")
    elsif !@site.fragment_exists?(target, fragment)
      add.call(:reference, "Missing fragment: #{reference}")
    end
  end
end

class SitemapAudit
  def initialize(site)
    @site = site
  end

  def findings
    sitemap = File.join(@site.root, "sitemap.xml")
    xml = Nokogiri::XML(File.read(sitemap)) { |config| config.strict.nonet }
    indexed = xml.xpath("//*[local-name()='url']/*[local-name()='loc']").filter_map do |location|
      @site.resolve(File.join(@site.root, "index.html"), location.text)&.first
    end.to_set

    @site.html_files.filter_map do |path|
      page = @site.relative_path(path)
      next if page == "404.html" || indexed.include?(path)

      doc = @site.document(path)
      noindex = doc.css("meta[name]").any? do |meta|
        %w[robots googlebot].include?(meta["name"].downcase) &&
          meta["content"].to_s.match?(/\bnoindex\b/i)
      end
      next if noindex || @site.immediate_redirect?(path)

      SiteAudit::Finding.new(category: :seo, page: page, message: "Page absent from sitemap; review whether it should be indexed")
    end
  end
end
