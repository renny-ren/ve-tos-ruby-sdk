# frozen_string_literal: true

require "spec_helper"

RSpec.describe TOS::Signer do
  let(:credentials) do
    TOS::Credentials.new(
      access_key_id: "AKIAIOSFODNN7EXAMPLE",
      secret_access_key: "wJalrXUtnFEMI/K7MDENG/bPxRfiCYEXAMPLEKEY"
    )
  end
  let(:signer) { described_class.new(credentials: credentials, region: "cn-beijing") }
  let(:fixed_time) { Time.utc(2026, 5, 8, 12, 0, 0) }

  describe "#sign_headers" do
    it "adds Authorization, X-Tos-Date, and X-Tos-Content-Sha256 headers" do
      headers = signer.sign_headers(
        method: "PUT",
        path: "/my-bucket/hello.txt",
        headers: { "Content-Type" => "text/plain" },
        body: "world",
        now: fixed_time
      )

      expect(headers["X-Tos-Date"]).to eq("20260508T120000Z")
      # SHA256("world")
      expect(headers["X-Tos-Content-Sha256"]).to eq(
        "486ea46224d1bb4fb680f34f7c9ad96a8f24ec88be73ea8e5a6c65260e9cb8a7"
      )
      expect(headers["Authorization"]).to start_with("TOS4-HMAC-SHA256 Credential=AKIAIOSFODNN7EXAMPLE/20260508/cn-beijing/tos/request,")
    end

    it "uses the empty-body sha for nil body" do
      headers = signer.sign_headers(method: "GET", path: "/my-bucket/", now: fixed_time)
      expect(headers["X-Tos-Content-Sha256"]).to eq(TOS::Signer::EMPTY_SHA256)
    end

    it "signs host, content-type, and x-tos-* headers" do
      headers = signer.sign_headers(
        method: "PUT",
        path: "/b/k",
        headers: {
          "Content-Type" => "image/png",
          "Host" => "b.tos-cn-beijing.volces.com",
          "x-tos-meta-foo" => "bar"
        },
        body: "x",
        now: fixed_time
      )

      auth = headers["Authorization"]
      signed_headers_part = auth[/SignedHeaders=([^,]+)/, 1]
      expect(signed_headers_part).to eq("content-type;host;x-tos-content-sha256;x-tos-date;x-tos-meta-foo")
    end

    it "is deterministic for the same inputs" do
      a = signer.sign_headers(method: "GET", path: "/b/k", now: fixed_time)
      b = signer.sign_headers(method: "GET", path: "/b/k", now: fixed_time)
      expect(a["Authorization"]).to eq(b["Authorization"])
    end

    it "produces different signatures for different methods" do
      a = signer.sign_headers(method: "GET", path: "/b/k", now: fixed_time)
      b = signer.sign_headers(method: "PUT", path: "/b/k", now: fixed_time)
      expect(a["Authorization"]).not_to eq(b["Authorization"])
    end

    it "includes X-Tos-Security-Token in signed headers when STS creds are used" do
      sts_signer = described_class.new(
        credentials: TOS::Credentials.new(
          access_key_id: "AK", secret_access_key: "SK", security_token: "TOKEN"
        ),
        region: "cn-beijing"
      )

      headers = sts_signer.sign_headers(method: "GET", path: "/b/k", now: fixed_time)
      expect(headers["X-Tos-Security-Token"]).to eq("TOKEN")
      expect(headers["Authorization"]).to include("x-tos-security-token")
    end
  end

  describe "#presign" do
    it "returns a fully-qualified URL with signing params in the query string" do
      url = signer.presign(
        method: "GET",
        host: "my-bucket.tos-cn-beijing.volces.com",
        path: "/hello.txt",
        expires_in: 600,
        now: fixed_time
      )

      expect(url).to start_with("https://my-bucket.tos-cn-beijing.volces.com/hello.txt?")
      expect(url).to include("X-Tos-Algorithm=TOS4-HMAC-SHA256")
      expect(url).to include("X-Tos-Expires=600")
      expect(url).to include("X-Tos-Credential=AKIAIOSFODNN7EXAMPLE%2F20260508%2Fcn-beijing%2Ftos%2Frequest")
      expect(url).to match(/X-Tos-Signature=[0-9a-f]{64}/)
    end
  end

  describe "#encode_path (idempotency)" do
    # Regression: callers pre-encode the path via Client#escape_key before
    # passing it to the signer, which then encoded again — so a CJK or
    # space-bearing filename signed to "%25E8%25A7..." while the URL sent
    # contained "%E8%A7...", and TOS rejected with "signature does not match".
    it "produces the same output whether the input is raw or already encoded" do
      [
        "/test/asciifile.mp4",
        "/test/视频 file+name.mp4",
        "/test/100% real.mp4",
        "/production/project_42/library/uploads/abc123_测试视频 (1).mp4",
      ].each do |raw|
        once = signer.send(:encode_path, raw)
        twice = signer.send(:encode_path, once)
        expect(twice).to eq(once), "expected encode_path to be idempotent for #{raw.inspect}"
      end
    end
  end

  describe "config validation" do
    it "rejects blank credentials" do
      expect {
        described_class.new(
          credentials: TOS::Credentials.new(access_key_id: "", secret_access_key: ""),
          region: "cn-beijing"
        )
      }.to raise_error(TOS::ConfigError, /credentials/)
    end

    it "rejects blank region" do
      expect {
        described_class.new(credentials: credentials, region: "")
      }.to raise_error(TOS::ConfigError, /region/)
    end
  end
end
