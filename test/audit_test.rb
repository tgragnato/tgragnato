# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require_relative "site"

class AuditTest < Minitest::Test
  def test_immediate_redirect_skips_metadata_lengths_but_not_ui_checks
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "redirect.html"), <<~HTML)
        <title>Short</title><meta name="description" content="Short">
        <meta http-equiv="refresh" content="0; URL=https://example.com/">
        <img src="/missing.png">
      HTML
      File.write(File.join(dir, "delayed.html"), <<~HTML)
        <title>Short</title><meta name="description" content="Short">
        <meta http-equiv="refresh" content="5; URL=https://example.com/">
      HTML

      findings = SiteAudit.new(BuiltSite.new(dir)).findings
      assert_equal ["delayed.html", "delayed.html"], findings.select { |finding| finding.category == :seo }.map(&:page)
      assert findings.any? { |finding| finding.page == "redirect.html" && finding.message.include?("Image missing alt") }
    end
  end

  def test_sitemap_audit_reports_missing_indexable_pages
    Dir.mktmpdir do |dir|
      {
        "index.html" => "",
        "listed.html" => "",
        "missing.html" => "",
        "delayed.html" => "<meta http-equiv='refresh' content='5; url=https://example.com/'>",
        "refresh.html" => "<meta http-equiv='refresh' content='0'>",
        "redirect.html" => "<meta http-equiv='ReFrEsH' content='0; URL=https://example.com/'>",
        "noindex.html" => "<meta name='robots' content='nofollow, NOINDEX'>",
        "404.html" => ""
      }.each { |name, content| File.write(File.join(dir, name), content) }
      File.write(File.join(dir, "sitemap.xml"), <<~XML)
        <urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
          <url><loc>https://tgragnato.it/blog/</loc></url>
          <url><loc>https://tgragnato.it/blog/listed.html</loc></url>
        </urlset>
      XML

      findings = SitemapAudit.new(BuiltSite.new(dir, baseurl: "/blog")).findings
      assert_equal ["delayed.html", "missing.html", "refresh.html"], findings.map(&:page).sort
      assert_equal :seo, findings.first.category
      assert_includes findings.first.message, "absent from sitemap"
    end
  end

  def test_title_length_is_advisory_and_uses_decoded_characters
    Dir.mktmpdir do |dir|
      {
        "short.html" => ("a" * 48) + "&amp;",
        "minimum.html" => ("a" * 49) + "&amp;",
        "maximum.html" => "é" * 60,
        "long.html" => "é" * 61
      }.each do |filename, title|
        File.write(File.join(dir, filename), "<meta charset='utf-8'><title>#{title}</title><main></main>")
      end

      findings = SiteAudit.new(BuiltSite.new(dir)).findings.select { |finding| finding.category == :seo }
      assert_equal ["long.html", "short.html"], findings.map(&:page).sort
      assert_includes findings.find { |finding| finding.page == "short.html" }.message, "49 characters"
      assert_includes findings.find { |finding| finding.page == "long.html" }.message, "61 characters"
    end
  end

  def test_meta_description_length_is_advisory_and_uses_decoded_characters
    Dir.mktmpdir do |dir|
      {
        "short.html" => ("a" * 108) + "&amp;",
        "minimum.html" => ("a" * 109) + "&amp;",
        "maximum.html" => "é" * 160,
        "long.html" => "é" * 161
      }.each do |filename, description|
        File.write(File.join(dir, filename), "<meta charset='utf-8'><meta name='description' content='#{description}'><main></main>")
      end

      findings = SiteAudit.new(BuiltSite.new(dir)).findings.select { |finding| finding.category == :seo }
      assert_equal ["long.html", "short.html"], findings.map(&:page).sort
      assert_includes findings.find { |finding| finding.page == "short.html" }.message, "109 characters"
      assert_includes findings.find { |finding| finding.page == "long.html" }.message, "161 characters"
    end
  end

  def test_local_links_and_accessibility_findings
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "index.html"), <<~HTML)
        <!doctype html><html lang="en"><title>Home</title><body>
        <main><h1>Title</h1><h3>Skipped</h3>
        <a href="/article.html#missing">Article</a>
        <a href="https://example.org/absent">External</a>
        <img src="/missing.png"><video src="/missing.mp4" poster="/missing-poster.png"></video>
        <button></button></main></body></html>
      HTML
      File.write(File.join(dir, "article.html"), "<h1 id='present'>Article</h1>")
      findings = SiteAudit.new(BuiltSite.new(dir)).findings.map(&:to_s).join("\n")

      assert_includes findings, "Image missing alt"
      assert_includes findings, "button without an accessible name"
      assert_includes findings, "Heading level skips from h1 to h3"
      assert_includes findings, "Missing fragment: /article.html#missing"
      assert_includes findings, "Missing local target: /missing.png"
      assert_includes findings, "Missing local target: /missing.mp4"
      assert_includes findings, "Missing local target: /missing-poster.png"
      refute_includes findings, "example.org"
    end
  end

  def test_resolves_baseurl_percent_encoded_paths_and_fragments
    Dir.mktmpdir do |dir|
      File.write(File.join(dir, "index.html"), "")
      File.write(File.join(dir, "caffè.html"), "<h1 id='test'>Title</h1>")
      site = BuiltSite.new(dir, baseurl: "/blog")
      target, fragment = site.resolve(File.join(dir, "index.html"), "/blog/caff%C3%A8.html#test")
      assert_equal File.join(dir, "caffè.html"), target
      assert site.fragment_exists?(target, fragment)
      assert_nil site.resolve(File.join(dir, "index.html"), "https://example.org/")
      assert_nil site.resolve(File.join(dir, "index.html"), "/outside").first
      assert_equal target, site.resolve(File.join(dir, "index.html"), "http://tgragnato.it/blog/caff%C3%A8.html").first
    end
  end
end
