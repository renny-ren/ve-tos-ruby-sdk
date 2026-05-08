# frozen_string_literal: true

module TOS
  # Lightweight wrapper around a Net::HTTPResponse so callers don't have to
  # know which HTTP library produced it.
  class Response
    attr_reader :status, :headers, :body

    def initialize(status:, headers:, body:)
      @status = status
      @headers = headers
      @body = body
    end

    def header(name)
      key = headers.keys.find { |k| k.downcase == name.downcase }
      key && headers[key]
    end

    def request_id
      header("x-tos-request-id") || header("x-tos-id-2")
    end

    def etag
      header("etag")&.delete('"')
    end

    def content_length
      header("content-length")&.to_i
    end

    def content_type
      header("content-type")
    end
  end
end
