# frozen_string_literal: true

require "net/http"
require "uri"
require "rexml/document"

module TOS
  # Low-level HTTP client. Holds credentials, region, endpoint resolution, and
  # signs every request via TOS::Signer.
  #
  # Endpoints follow the pattern `tos-{region}.volces.com` by default; pass
  # `endpoint:` to override (e.g. for a private endpoint or a custom domain).
  # When a `bucket` is supplied per-call, it is prepended as a sub-domain:
  # `https://{bucket}.{endpoint}/{key}`.
  class Client
    DEFAULT_OPEN_TIMEOUT = 10
    DEFAULT_READ_TIMEOUT = 120

    attr_reader :region, :endpoint, :signer

    def initialize(access_key_id:, secret_access_key:, region:, endpoint: nil,
                   security_token: nil, open_timeout: DEFAULT_OPEN_TIMEOUT,
                   read_timeout: DEFAULT_READ_TIMEOUT, logger: nil)
      @region = region.to_s
      @endpoint = (endpoint || "tos-#{@region}.volces.com").sub(%r{^https?://}, "")
      @signer = Signer.new(
        credentials: Credentials.new(
          access_key_id: access_key_id,
          secret_access_key: secret_access_key,
          security_token: security_token
        ),
        region: @region
      )
      @open_timeout = open_timeout
      @read_timeout = read_timeout
      @logger = logger
    end

    def bucket(name)
      Bucket.new(client: self, name: name)
    end

    # Performs a signed request. `headers` is the caller's view of the
    # request — Authorization/X-Tos-Date/etc. are added automatically.
    def request(method:, host:, path:, query: {}, headers: {}, body: nil, stream: nil)
      uri = URI("https://#{host}#{path}")
      uri.query = signer.send(:encode_query, query) unless query.empty?

      req = build_request(method, uri, body)
      headers.each { |k, v| req[k] = v }
      req["Host"] = host
      req["Content-Length"] = body ? body.bytesize.to_s : "0"

      signed = signer.sign_headers(
        method: method, path: path, query: query,
        headers: headers, body: body
      )
      signed.each { |k, v| req[k] = v }
      # Signer-only headers that aren't in the user's `headers` hash.
      %w[Authorization X-Tos-Date X-Tos-Content-Sha256 X-Tos-Security-Token].each do |k|
        req[k] = signed[k] if signed[k]
      end

      do_request(uri, req, stream: stream)
    end

    def presign(method:, bucket:, key:, query: {}, expires_in: 3600)
      host = "#{bucket}.#{@endpoint}"
      path = "/#{escape_key(key)}"
      signer.presign(method: method, host: host, path: path, query: query, expires_in: expires_in)
    end

    def host_for(bucket)
      "#{bucket}.#{@endpoint}"
    end

    def escape_key(key)
      signer.send(:encode_path, "/#{key}").sub(%r{^/}, "")
    end

    private

    def build_request(method, uri, body)
      klass = case method.to_s.upcase
              when "GET"    then Net::HTTP::Get
              when "PUT"    then Net::HTTP::Put
              when "POST"   then Net::HTTP::Post
              when "DELETE" then Net::HTTP::Delete
              when "HEAD"   then Net::HTTP::Head
              else raise ArgumentError, "unsupported HTTP method: #{method}"
              end
      req = klass.new(uri.request_uri)
      req.body = body if body
      req
    end

    def do_request(uri, req, stream:)
      http = Net::HTTP.new(uri.host, uri.port)
      http.use_ssl = uri.scheme == "https"
      http.open_timeout = @open_timeout
      http.read_timeout = @read_timeout

      @logger&.info("[TOS] #{req.method} #{uri}")

      if stream
        body_chunks = []
        res = http.request(req) do |response|
          response.read_body do |chunk|
            stream.call(chunk)
            body_chunks << chunk if response.code.to_i >= 400
          end
        end
        validate!(res, body_chunks.join)
        Response.new(status: res.code.to_i, headers: header_hash(res), body: nil)
      else
        res = http.request(req)
        validate!(res, res.body.to_s)
        Response.new(status: res.code.to_i, headers: header_hash(res), body: res.body.to_s)
      end
    rescue Net::OpenTimeout, Net::ReadTimeout, SocketError, Errno::ECONNREFUSED => e
      raise NetworkError, "TOS network error: #{e.class}: #{e.message}"
    end

    def validate!(res, body)
      code = res.code.to_i
      return if code.between?(200, 299)

      message, error_code, request_id = parse_error(body, res)
      raise ServerError.new(
        "TOS API error (#{code}): #{message}",
        status: code, code: error_code, request_id: request_id, body: body
      )
    end

    def parse_error(body, res)
      request_id = res["x-tos-request-id"]
      return [body, nil, request_id] if body.empty?

      doc = REXML::Document.new(body)
      code = doc.root&.elements&.[]("Code")&.text
      message = doc.root&.elements&.[]("Message")&.text || body
      request_id ||= doc.root&.elements&.[]("RequestId")&.text
      [message, code, request_id]
    rescue REXML::ParseException
      [body, nil, request_id]
    end

    def header_hash(res)
      {}.tap do |h|
        res.each_header { |k, v| h[k] = v }
      end
    end
  end
end
