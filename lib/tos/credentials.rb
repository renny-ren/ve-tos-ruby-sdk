# frozen_string_literal: true

module TOS
  # Static credentials. STS sessions can be supplied via `security_token`.
  Credentials = Struct.new(:access_key_id, :secret_access_key, :security_token, keyword_init: true) do
    def self.from(value)
      case value
      when Credentials then value
      when Hash then new(**value.transform_keys(&:to_sym))
      else raise ConfigError, "credentials must be a TOS::Credentials or Hash"
      end
    end

    def valid?
      access_key_id.to_s.length.positive? && secret_access_key.to_s.length.positive?
    end
  end
end
