# frozen_string_literal: true

require "openssl"
require "erb"

module TOS
  # Signs HTTP requests for the TOS object service using TOS4-HMAC-SHA256
  # (AWS SigV4 with the "tos" service name)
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
    def sign_headers(method:, path:, query: {}, headers: {}, body: nil, now: Time.now.utc)
      datetime = now.strftime("%Y%m%dT%H%M%SZ")
      content_sha = body ? sha256_hex(body) : EMPTY_SHA256

      out = headers.dup
      out["X-Tos-Date"] = datetime
      out["X-Tos-Content-Sha256"] = content_sha
      out["X-Tos-Security-Token"] = @credentials.security_token if @credentials.security_token

      signed = signed_headers(out)
      out["Authorization"] = authorization(method, path, query, signed, content_sha, datetime)
      out
    end

    # Build a presigned URL with all signing material in the query string.
    def presign(method:, host:, path:, query: {}, expires_in: 3600, now: Time.now.utc)
      datetime = now.strftime("%Y%m%dT%H%M%SZ")
      params = query.merge(
        "X-Tos-Algorithm" => ALGORITHM,
        "X-Tos-Credential" => "#{@credentials.access_key_id}/#{credential_scope(datetime[0, 8])}",
        "X-Tos-Date" => datetime,
        "X-Tos-Expires" => expires_in.to_s,
        "X-Tos-SignedHeaders" => "",
      )
      params["X-Tos-Security-Token"] = @credentials.security_token if @credentials.security_token

      params["X-Tos-Signature"] = sign(method, path, params, [], UNSIGNED_PAYLOAD, datetime)
      "https://#{host}#{path}?#{encode_query(params)}"
    end

    private

    # Default policy: sign `host`, `content-type`, and any `x-tos-*` header.
    def signed_headers(headers)
      headers
        .map { |k, v| [k.to_s.downcase, normalize_value(v)] }
        .select { |k, _| k == "host" || k == "content-type" || k.start_with?("x-tos-") }
        .sort
    end

    def authorization(method, path, query, signed, content_sha, datetime)
      header_list = signed.map(&:first).join(";")
      signature = sign(method, path, query, signed, content_sha, datetime)
      "#{ALGORITHM} Credential=#{@credentials.access_key_id}/#{credential_scope(datetime[0, 8])}," \
      "SignedHeaders=#{header_list},Signature=#{signature}"
    end

    def sign(method, path, query, signed, content_sha, datetime)
      canonical = canonical_request(method, path, query, signed, content_sha)
      string_to_sign = [ALGORITHM, datetime, credential_scope(datetime[0, 8]), sha256_hex(canonical)].join("\n")
      hmac_hex(signing_key(datetime[0, 8]), string_to_sign)
    end

    def canonical_request(method, path, query, signed, content_sha)
      [
        method.to_s.upcase,
        encode_path(path),
        encode_query(query),
        signed.map { |k, v| "#{k}:#{v}\n" }.join,
        signed.map(&:first).join(";"),
        content_sha,
      ].join("\n")
    end

    def credential_scope(date)
      "#{date}/#{@region}/#{SERVICE}/#{REQUEST}"
    end

    def signing_key(date)
      key = hmac(@credentials.secret_access_key, date)
      key = hmac(key, @region)
      key = hmac(key, SERVICE)
      hmac(key, REQUEST)
    end

    def normalize_value(value)
      Array(value).map { |v| v.to_s.split(/\s+/).join(" ") }.join(",")
    end

    def encode_path(path)
      path.split("/", -1).map { |seg| ERB::Util.url_encode(percent_decode(seg)) }.join("/")
    end

    def percent_decode(seg)
      seg.b.gsub(/%([0-9A-Fa-f]{2})/) { $1.to_i(16).chr }.force_encoding("UTF-8")
    end

    def encode_query(query)
      query.flat_map { |k, vs| Array(vs).map { |v| [ERB::Util.url_encode(k.to_s), ERB::Util.url_encode(v.to_s)] } }
           .sort
           .map { |k, v| "#{k}=#{v}" }
           .join("&")
    end

    def sha256_hex(data) = OpenSSL::Digest::SHA256.hexdigest(data.to_s)
    def hmac(key, data) = OpenSSL::HMAC.digest("SHA256", key, data)
    def hmac_hex(key, data) = OpenSSL::HMAC.hexdigest("SHA256", key, data)
  end
end
