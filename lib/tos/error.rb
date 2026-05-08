# frozen_string_literal: true

module TOS
  class Error < StandardError
    attr_reader :status, :code, :request_id, :body

    def initialize(message, status: nil, code: nil, request_id: nil, body: nil)
      super(message)
      @status = status
      @code = code
      @request_id = request_id
      @body = body
    end
  end

  # Raised when configuration is missing/invalid (no network call attempted).
  class ConfigError < Error; end

  # Raised when the network call fails before reaching TOS.
  class NetworkError < Error; end

  # Raised on HTTP 4xx/5xx responses from TOS.
  class ServerError < Error; end
end
