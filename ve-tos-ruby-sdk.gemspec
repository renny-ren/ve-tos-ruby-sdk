# frozen_string_literal: true

require_relative "lib/tos/version"

Gem::Specification.new do |spec|
  spec.name = "ve-tos-ruby-sdk"
  spec.version = TOS::VERSION
  spec.authors = ["Renny"]
  spec.summary = "Minimal Ruby SDK for Volcengine TOS (Torch Object Storage)"
  spec.description = "Ruby SDK for Volcengine TOS object storage. " \
                     "Implements the operations needed to back ActiveStorage: " \
                     "PutObject, GetObject (range), HeadObject, DeleteObject, " \
                     "DeleteMultipleObjects, ListObjectsV2, and presigned URLs."
  spec.license = "MIT"
  spec.required_ruby_version = ">= 2.7.0"

  spec.files = Dir["lib/**/*.rb", "README.md", "LICENSE", "ve-tos-ruby-sdk.gemspec"]
  spec.require_paths = ["lib"]

  # rexml is no longer a default gem under Bundler-managed contexts.
  spec.add_dependency "rexml", ">= 3.2"

  spec.add_development_dependency "rspec", "~> 3.12"
  spec.add_development_dependency "webmock", "~> 3.18"
end
