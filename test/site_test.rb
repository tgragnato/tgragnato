# frozen_string_literal: true

require "minitest/autorun"
require "find"
require_relative "site"

class SiteTest < Minitest::Test
  SITE = BuiltSite.new(ENV.fetch("SITE_DIR", "_site"), baseurl: ENV.fetch("SITE_BASEURL", ""))

  def test_required_pages_exist
    %w[index.html 404.html sitemap.xml].each do |file|
      assert File.file?(File.join(SITE.root, file)), "Missing generated file: #{file}"
    end
    assert_operator SITE.html_files.size, :>, 2, "No articles or collection pages were generated"
  end

  def test_only_well_known_hidden_files_are_published
    unexpected = []
    Find.find(SITE.root) do |path|
      parts = SITE.relative_path(path).split("/")
      unexpected << parts.join("/") if parts.each_with_index.any? do |part, index|
        part.start_with?(".") && part != "." && !(index.zero? && part == ".well-known")
      end
    end
    assert_empty unexpected, "Unexpected hidden files in site:\n#{unexpected.join("\n")}"
  end

  def test_well_known_nodeinfo_is_generated_with_a_local_target
    path = File.join(SITE.root, ".well-known", "nodeinfo")
    assert File.file?(path), "Missing .well-known/nodeinfo"
    links = JSON.parse(File.read(path)).fetch("links")
    assert_operator links.size, :>, 0, "Nodeinfo discovery has no links"
    links.each do |link|
      target = SITE.resolve(path, link.fetch("href"))
      assert target && target.first && File.file?(target.first), "Missing nodeinfo target: #{link['href']}"
    end
  end

  def test_generated_pages_have_essential_metadata
    errors = SITE.html_files.flat_map do |path|
      doc = SITE.document(path)
      required = {
        "document language" => doc.at_css("html")&.[]("lang"),
        "title" => doc.at_css("head title")&.text,
        "description" => doc.at_css("meta[name='description']")&.[]("content"),
        "canonical" => doc.at_css("link[rel='canonical']")&.[]("href")
      }
      required.filter_map { |name, value| "#{SITE.relative_path(path)}: missing #{name}" if value.to_s.strip.empty? }
    end
    assert_empty errors, errors.join("\n")
  end

  def test_pages_have_one_main_landmark_containing_primary_content
    errors = SITE.html_files.filter_map do |path|
      doc = SITE.document(path)
      main = doc.at_css("body > main")
      valid = doc.css("main, [role='main']").size == 1 && main &&
        (main.matches?(".content") || main.at_css(".content")) &&
        (doc.css(".slideshow").empty? || main.at_css(".slideshow"))
      "#{SITE.relative_path(path)}: expected one main containing the content and slideshow" unless valid
    end
    assert_empty errors, errors.join("\n")
  end

  def test_json_ld_is_valid_json
    errors = []
    scripts = 0
    SITE.html_files.each do |path|
      SITE.document(path).css("script[type='application/ld+json']").each do |node|
        scripts += 1
        begin
          data = JSON.parse(node.text)
          errors << "#{SITE.relative_path(path)}: JSON-LD is not an object" unless data.is_a?(Hash)
        rescue JSON::ParserError => e
          errors << "#{SITE.relative_path(path)}: #{e.message}"
        end
      end
    end
    assert_operator scripts, :>, 0, "No JSON-LD found in generated articles"
    assert_empty errors, errors.join("\n")
  end

  def test_sitemap_is_xml_and_local_entries_exist
    path = File.join(SITE.root, "sitemap.xml")
    xml = Nokogiri::XML(File.read(path)) { |config| config.strict.nonet }
    locations = xml.xpath("//*[local-name()='url']/*[local-name()='loc']")
    assert_operator locations.size, :>, 0, "Sitemap has no page entries"
    errors = locations.filter_map do |location|
      target = SITE.resolve(File.join(SITE.root, "index.html"), location.text)
      "#{location.text}: target missing or not local" unless target && target.first && File.file?(target.first)
    end
    assert_empty errors, errors.join("\n")
  end

  def test_hreflang_links_target_pages_in_the_declared_language
    errors = []
    SITE.html_files.each do |path|
      SITE.document(path).css("link[rel='alternate'][hreflang]").each do |node|
        target = SITE.resolve(path, node["href"].to_s)
        if !target || !target.first || !File.file?(target.first)
          errors << "#{SITE.relative_path(path)}: missing translation #{node['href']}"
        elsif SITE.document(target.first).at_css("html")&.[]("lang") != node["hreflang"]
          errors << "#{SITE.relative_path(path)}: language mismatch for #{node['href']}"
        end
      end
    end
    assert_empty errors, errors.join("\n")
  end

  def test_local_links_and_assets_exist
    errors = SiteAudit.new(SITE).findings.select { |finding| finding.category == :reference }
    assert_empty errors, errors.join("\n")
  end
end
