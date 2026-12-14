# frozen_string_literal: true

require_relative "site"
require_relative "post_audit"

site = BuiltSite.new(ENV.fetch("SITE_DIR", "_site"), baseurl: ENV.fetch("SITE_BASEURL", ""))
findings = SiteAudit.new(site).findings + SitemapAudit.new(site).findings + PostAudit.new(File.expand_path("..", __dir__)).findings

puts "Static UI, metadata, sitemap, local link and post audit"
puts "Pages: #{site.html_files.size}; findings: #{findings.size}"
puts "UI, metadata and post findings are advisory; local reference failures are also checked by the test suite."
puts
puts findings.map(&:to_s)
