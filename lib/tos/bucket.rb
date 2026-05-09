# frozen_string_literal: true

module TOS
  # All operations are bucket-scoped: get a bucket via `client.bucket(name)`
  # then call put_object / get_object / etc. on it.
  class Bucket
    attr_reader :name, :client

    def initialize(client:, name:)
      raise ConfigError, "bucket name is required" if name.to_s.empty?

      @client = client
      @name = name.to_s
    end

    def put_object(key, body, content_type: nil, content_md5: nil, metadata: {}, headers: {})
      h = headers.dup
      h["Content-Type"] = content_type if content_type
      h["Content-MD5"] = content_md5 if content_md5
      metadata.each { |k, v| h["x-tos-meta-#{k}"] = v.to_s }

      body_str = body.respond_to?(:read) ? body.read : body.to_s
      client.request(method: :put, host: host, path: path_for(key), headers: h, body: body_str)
    end

    # Returns the response with the body loaded. For large objects, pass a
    # block which receives streamed chunks.
    def get_object(key, range: nil, headers: {}, &block)
      h = headers.dup
      h["Range"] = format_range(range) if range

      client.request(method: :get, host: host, path: path_for(key), headers: h, stream: block)
    end

    def head_object(key, headers: {})
      client.request(method: :head, host: host, path: path_for(key), headers: headers)
    end

    def delete_object(key)
      client.request(method: :delete, host: host, path: path_for(key))
    end

    # Lists up to `max_keys` objects under `prefix`. Pass the previous
    # response's `next_continuation_token` to page through results.
    #
    # Returns a Hash:
    #   {
    #     keys: ["foo/bar.txt", ...],
    #     is_truncated: true|false,
    #     next_continuation_token: "...",
    #     raw: TOS::Response
    #   }
    def list_objects(prefix: nil, max_keys: 1000, continuation_token: nil)
      query = { "list-type" => "2", "max-keys" => max_keys.to_s }
      query["prefix"] = prefix if prefix
      query["continuation-token"] = continuation_token if continuation_token

      res = client.request(method: :get, host: host, path: "/", query: query)
      parse_list_response(res)
    end

    # Deletes up to 1000 objects in a single request.
    def delete_multiple_objects(keys, quiet: true)
      keys = Array(keys).reject { |k| k.to_s.empty? }
      return [] if keys.empty?

      body = JSON.generate(
        Quiet: quiet,
        Objects: keys.map { |k| { Key: k.to_s } },
      )
      content_md5 = OpenSSL::Digest::MD5.base64digest(body)

      client.request(
        method: :post,
        host: host,
        path: "/",
        query: { "delete" => "" },
        headers: { "Content-Type" => "application/json", "Content-MD5" => content_md5 },
        body: body,
      )
    end

    def host
      client.host_for(name)
    end

    def path_for(key)
      "/#{client.escape_key(key)}"
    end

    private

    def format_range(range)
      first = range.begin
      last = range.exclude_end? ? range.end - 1 : range.end
      "bytes=#{first}-#{last}"
    end

    def parse_list_response(res)
      data = JSON.parse(res.body)
      keys = (data["Contents"] || []).map { |obj| obj["Key"] }

      {
        keys: keys,
        is_truncated: data["IsTruncated"] == true,
        next_continuation_token: data["NextContinuationToken"],
        raw: res,
      }
    end
  end
end
