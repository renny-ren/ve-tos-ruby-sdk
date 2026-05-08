# frozen_string_literal: true

require "openssl"

require_relative "tos/version"
require_relative "tos/error"
require_relative "tos/credentials"
require_relative "tos/signer"
require_relative "tos/response"
require_relative "tos/client"
require_relative "tos/bucket"

# A minimal Ruby SDK for Volcengine TOS (Torch Object Storage).
#
#   client = TOS::Client.new(
#     access_key_id: ENV["TOS_ACCESS_KEY_ID"],
#     secret_access_key: ENV["TOS_SECRET_ACCESS_KEY"],
#     region: "cn-beijing"
#   )
#   bucket = client.bucket("my-bucket")
#   bucket.put_object("hello.txt", "world", content_type: "text/plain")
module TOS
end
