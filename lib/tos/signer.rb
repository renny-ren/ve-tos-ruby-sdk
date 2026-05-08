# frozen_string_literal: true

require "openssl"
require "time"
require "uri"
require "cgi"

module TOS
  # Signs HTTP requests for the TOS object service using the
  # TOS4-HMAC-SHA256 scheme (analogous to AWS SigV4, but with the "tos"
  # service name and a slightly different signed-header policy: by default
  # only `content-type` and any `x-tos-*` headers are signed).
  #
  # Reference: https://github.com/volcengine/ve-tos-golang-sdk/blob/master/tos/sign_v4.go
  class Signer
    ALGORITHM = "TOS4-HMAC-SHA256"
    SERVICE = "tos"
    REQUEST = "request"
    EMPTY_SHA256 = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
    UNSIGNED_PAYLOAD = "UNSIGNED-PAYLOAD"

    attr_reader :credentials, :region

    def initialize(credentials:, region:)
      @credentials = Credentials.from(credentials)
      raise ConfigError, "TOS credentials are missing access_key_id/secret_access_key" unless @credentials.valid?
      raise ConfigError, "TOS region is required" if region.to_s.empty?

      @region = region.to_s
    end

    # Sign a request and return a Hash of headers to add (Authorization,
    # X-Tos-Date, X-Tos-Content-Sha256, plus X-Tos-Security-Token when STS
    # credentials are used).
    #
    # @param method [String] HTTP method, uppercased (e.g. "PUT")
    # @param path [String] URI path starting with "/" (e.g. "/bucket/key")
    # @param query [Hash{String=>String,Array<String>}] query params
    # @param headers [Hash] existing request headers (case-insensitive keys)
    # @param body [String, nil] request body — may be nil for GET/HEAD/DELETE
    # @param now [Time] override for testing
    def sign_headers(method:, path:, query: {}, headers: {}, body: nil, now: Time.now.utc)
      datetime = now.strftime("%Y%m%dT%H%M%SZ")
      date = datetime[0, 8]
      content_sha = body ? sha256_hex(body) : EMPTY_SHA256

      working_headers = headers.dup
      working_headers["X-Tos-Date"] = datetime
      working_headers["X-Tos-Content-Sha256"] = content_sha
      working_headers["X-Tos-Security-Token"] = @credentials.security_token if @credentials.security_token

      signed_headers = filter_signed_headers(working_headers)

      canonical_request = build_canonical_request(
        method: method.to_s.upcase,
        path: path,
        query: query,
        signed_headers: signed_headers,
        content_sha: content_sha
      )

      credential_scope = "#{date}/#{@region}/#{SERVICE}/#{REQUEST}"
      string_to_sign = [ALGORITHM, datetime, credential_scope, sha256_hex(canonical_request)].join("\n")

      signing_key = derive_signing_key(date)
      signature = hmac_hex(signing_key, string_to_sign)

      authorization = build_authorization_header(signed_headers, credential_scope, signature)
      working_headers["Authorization"] = authorization

      working_headers
    end

    # Build a presigned URL with all signing material in the query string.
    # Returns a fully-qualified URL.
    def presign(method:, host:, path:, query: {}, expires_in: 3600, now: Time.now.utc)
      datetime = now.strftime("%Y%m%dT%H%M%SZ")
      date = datetime[0, 8]
      credential_scope = "#{date}/#{@region}/#{SERVICE}/#{REQUEST}"

      query_with_sig = query.dup
      query_with_sig["X-Tos-Algorithm"] = ALGORITHM
      query_with_sig["X-Tos-Credential"] = "#{@credentials.access_key_id}/#{credential_scope}"
      query_with_sig["X-Tos-Date"] = datetime
      query_with_sig["X-Tos-Expires"] = expires_in.to_s
      query_with_sig["X-Tos-SignedHeaders"] = ""
      query_with_sig["X-Tos-Security-Token"] = @credentials.security_token if @credentials.security_token

      canonical_request = build_canonical_request(
        method: method.to_s.upcase,
        path: path,
        query: query_with_sig,
        signed_headers: [],
        content_sha: UNSIGNED_PAYLOAD
      )

      string_to_sign = [ALGORITHM, datetime, credential_scope, sha256_hex(canonical_request)].join("\n")
      signing_key = derive_signing_key(date)
      query_with_sig["X-Tos-Signature"] = hmac_hex(signing_key, string_to_sign)

      "https://#{host}#{path}?#{encode_query(query_with_sig)}"
    end

    private

    # Default policy mirrors the Go SDK: only `content-type` (lower-case) and
    # any `x-tos-*` header is signed. `host` is intentionally NOT signed.
    def filter_signed_headers(headers)
      headers.each_with_object([]) do |(name, value), acc|
        key = name.to_s.downcase
        next unless key == "content-type" || key.start_with?("x-tos-")

        acc << [key, normalize_value(value)]
      end.sort_by(&:first)
    end

    def build_canonical_request(method:, path:, query:, signed_headers:, content_sha:)
      canonical_headers = signed_headers.map { |k, v| "#{k}:#{v}\n" }.join
      header_list = signed_headers.map(&:first).join(";")

      [
        method,
        encode_path(path),
        encode_query(query),
        canonical_headers,
        header_list,
        content_sha
      ].join("\n")
    end

    def build_authorization_header(signed_headers, credential_scope, signature)
      header_list = signed_headers.map(&:first).join(";")
      "#{ALGORITHM} Credential=#{@credentials.access_key_id}/#{credential_scope}," \
        "SignedHeaders=#{header_list},Signature=#{signature}"
    end

    def derive_signing_key(date)
      k_date = hmac(@credentials.secret_access_key, date)
      k_region = hmac(k_date, @region)
      k_service = hmac(k_region, SERVICE)
      hmac(k_service, REQUEST)
    end

    def normalize_value(value)
      Array(value).map { |v| v.to_s.split(/\s+/).join(" ") }.join(",")
    end

    # RFC 3986 percent-encoding for the URI path. Slashes are preserved.
    def encode_path(path)
      path.split("/", -1).map { |segment| uri_escape(segment) }.join("/")
    end

    # Sort by key, then by value, encode and join with `&`.
    def encode_query(query)
      pairs = []
      query.each do |key, values|
        Array(values).each do |value|
          pairs << [uri_escape(key.to_s), uri_escape(value.to_s)]
        end
      end
      pairs.sort.map { |k, v| "#{k}=#{v}" }.join("&")
    end

    def uri_escape(str)
      # URI.encode_www_form_component encodes space as "+", which is wrong for
      # SigV4. Use a manual escape that matches Go's url.QueryEscape rules
      # (which percent-encodes everything except unreserved chars), but preserve
      # nothing else.
      str.b.gsub(/([^A-Za-z0-9\-_.~])/) { format("%%%02X", $1.ord) }
    end

    def sha256_hex(data)
      OpenSSL::Digest::SHA256.hexdigest(data.to_s)
    end

    def hmac(key, data)
      OpenSSL::HMAC.digest("SHA256", key, data)
    end

    def hmac_hex(key, data)
      OpenSSL::HMAC.hexdigest("SHA256", key, data)
    end
  end
end
