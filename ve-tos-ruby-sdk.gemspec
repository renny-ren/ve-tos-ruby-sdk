# frozen_string_literal: true

require_relative "lib/tos/version"

Gem::Specification.new do |spec|
  spec.name = "ve-tos-ruby-sdk"
  spec.version = TOS::VERSION
  spec.authors = ["Renny"]
  spec.summary = "Ruby SDK for Volcengine TOS (Torch Object Storage)"
  spec.description = "Ruby SDK for Volcengine TOS object storage. " \
                     "PutObject, GetObject (range), HeadObject, DeleteObject, " \
                     "DeleteMultipleObjects, ListObjectsV2, and presigned URLs."
  spec.license = "Apache-2.0"
  spec.required_ruby_version = ">= 2.7.0"

  spec.files = Dir["lib/**/*.rb", "README.md", "LICENSE", "ve-tos-ruby-sdk.gemspec"]
  spec.require_paths = ["lib"]

  # rexml is no longer a default gem under Bundler-managed contexts.
  spec.add_dependency "rexml", ">= 3.2"

  spec.add_development_dependency "rspec", "~> 3.12"
  spec.add_development_dependency "webmock", "~> 3.18"
end
