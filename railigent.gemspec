# frozen_string_literal: true

require_relative "lib/railigent/version"

Gem::Specification.new do |spec|
  spec.name = "railigent"
  spec.version = Railigent::VERSION
  spec.authors = ["Goktug Erol"]
  spec.email = ["92269361+the-d3fender@users.noreply.github.com"]

  spec.summary = "Agentic Intelligence on Rails"
  spec.description = <<~DESC.strip
    Railigent is a production-oriented, open-source agentic AI framework designed
    specifically for Ruby on Rails. Build reliable AI agents with clean Ruby DSLs,
    provider-independent adapters (Ollama by default, OpenAI, Anthropic, Gemini,
    and custom providers), secure schema-validated tool calling, optional Active
    Record persistence, Active Job background execution, multi-agent workflows,
    streaming, and ActiveSupport::Notifications observability.
  DESC
  spec.homepage = "https://github.com/the-d3fender/railigent"
  spec.license = "MIT"
  spec.required_ruby_version = ">= 4.1.0"

  spec.metadata = {
    "source_code_uri" => spec.homepage,
    "changelog_uri" => "#{spec.homepage}/blob/main/CHANGELOG.md",
    "bug_tracker_uri" => "#{spec.homepage}/issues",
    "documentation_uri" => "#{spec.homepage}/tree/main/docs",
    "rubygems_mfa_required" => "true"
  }

  spec.files = Dir.glob(
    "{lib,exe}/**/*",
    File::FNM_DOTMATCH
  ).reject { |f| File.directory?(f) } + %w[
    CHANGELOG.md
    CODE_OF_CONDUCT.md
    CONTRIBUTING.md
    LICENSE
    README.md
    SECURITY.md
  ].select { |f| File.exist?(f) }

  spec.bindir = "exe"
  spec.executables = spec.files.grep(%r{\Aexe/}) { |f| File.basename(f) }
  spec.require_paths = ["lib"]

  spec.add_dependency "activejob", ">= 8.1.4.1"
  spec.add_dependency "activesupport", ">= 8.1.4.1"
  spec.add_dependency "railties", ">= 8.1.4.1"
  spec.add_dependency "zeitwerk", ">= 2.6"

  spec.add_development_dependency "activerecord", ">= 8.1.4.1"
  spec.add_development_dependency "minitest", ">= 5.25"
  spec.add_development_dependency "rake", ">= 13.0"
  spec.add_development_dependency "sqlite3", ">= 2.0"
end
