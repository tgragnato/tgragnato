# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require "fileutils"
require_relative "post_audit"

class PostAuditTest < Minitest::Test
  def with_post(front_matter, body)
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, "_posts"))
      FileUtils.mkdir_p(File.join(dir, "_data"))
      File.write(File.join(dir, "_config.yml"), "url: https://example.com\n")
      File.write(File.join(dir, "_data", "prefetch.yml"), "- global.example\n")
      File.write(File.join(dir, "_posts", "2024-01-01-test.md"), "---\n#{front_matter}\n---\n#{body}")
      yield PostAudit.new(dir).findings.map(&:message)
    end
  end

  def test_missing_fields_and_image_metadata
    with_post("title: Test\nimages:\n  - loc: /image.png", "![alt](/image.png)\n![other](/other.png)") do |findings|
      %w[title_marker description layout lang].each do |field|
        assert_includes findings, "Missing front matter field: #{field}"
      end
      assert_includes findings, "Image entry 1 missing caption"
      assert_includes findings, "Image missing from front matter: /other.png"
      refute_includes findings, "Image missing from front matter: /image.png"
    end
  end

  def test_links_images_and_code_use_markdown_semantics
    front_matter = <<~YAML
      title: Test
      title_marker: Test
      description: Description
      layout: default
      lang: en
      images:
        - loc: /caf%C3%A9.png
          caption: Coffee
      prefetch:
        - local.example
        - global.example
    YAML
    body = <<~MARKDOWN
      ![Coffee](/café.png)
      [Global](https://global.example/a) [Local][local]
      [Missing](https://missing.example/a) [Again](https://missing.example/b)
      [Internal](/internal) [Home](https://example.com/) [Mail](mailto:user@example.net)

      [local]: https://local.example/path

      ```
      ![code](/ignored.png) [code](https://ignored.example)
      ```
    MARKDOWN
    with_post(front_matter, body) do |findings|
      assert_equal [
        "Prefetch domain already configured globally: global.example",
        "Link domain missing from prefetch: missing.example"
      ], findings
    end
  end

  def test_numeric_title_marker_counts_as_set
    front_matter = "title: Test\ntitle_marker: 2026\ndescription: Text\nlayout: default\nlang: en"
    with_post(front_matter, "") do |findings|
      assert_empty findings
    end
  end

  def test_invalid_images_and_prefetch_are_reported
    front_matter = "title: Test\ntitle_marker: Test\ndescription: Text\nlayout: default\nlang: en\nimages: wrong\nprefetch: wrong"
    with_post(front_matter, "![Image](/image.png) [Link](https://link.example)") do |findings|
      assert_includes findings, "Front matter images must be a list"
      assert_includes findings, "Front matter prefetch must be a list"
    end
  end
end
