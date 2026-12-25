# frozen_string_literal: true

require "spec_helper"

describe OmniAuth::Strategies::IdCatMobil do
  subject do
    strategy
  end

  let(:access_token) { instance_double("AccessToken", options: {}) }
  let(:parsed_response) { instance_double("ParsedResponse") }
  let(:response) { instance_double("Response", parsed: parsed_response) }
  let(:strategy) do
    described_class.new(
      app,
      "CLIENT_ID",
      "CLIENT_SECRET",
      "https://identitats-pre.aoc.cat"
    )
  end
  let(:app) do
    lambda do |_env|
      [200, {}, ["Hello."]]
    end
  end
  let(:uid) { { "identifier" => "123456789" } }
  let(:info) do
    {
      "email" => "email@example.net",
      "name" => "Oriol",
      "prefix" => "972",
      "phone" => "505152",
      "surname1" => "Junquerol",
      "surname2" => "Balaguer",
      "surnames" => "Junquerol Balaguer",
      "countryCode" => "CAT"
    }
  end
  let(:extra) do
    {
      "identifier_type" => "1",
      "method" => "idcatmobil",
      "assurance_level" => "low",
      "status" => "ok"
    }
  end
  let(:raw_info_hash) do
    uid.merge(info).merge(extra)
  end

  before do
    allow(strategy).to receive(:access_token).and_return(access_token)
    OmniAuth.config.full_host= "https://test.participa.gencat.cat"
    allow(strategy).to receive(:script_name).and_return("")
    allow(strategy).to receive(:callback_path).and_return("/users/auth/idcat_mobil/callback")
  end

  describe "client options" do
    it "has correct name" do
      expect(subject.options.name).to eq(:idcat_mobil)
    end

    it "has correct site" do
      expect(subject.client.site).to eq("https://identitats-pre.aoc.cat")
    end

    it "has correct authorize url" do
      expect(subject.client.options[:authorize_url]).to eq("https://identitats-pre.aoc.cat/o/oauth2/auth")
    end

    it "has correct authorize params" do
      # https://identitats-pre.aoc.cat/o/oauth2/auth?client_id=xxxxxx&redirect_uri=http%3A%2F%2Flocalhost%3A3000%2Fusers%2Fauth%2Fidcat_mobil%2Fcallback&response_type=code&state=2ec1a9a9db94fbce7f19ee30d682ab75f97f4fd67848773c&approval_prompt=auto&scope=autenticacio_usuari&response_type=code
      expect(subject.client.id).to eq("CLIENT_ID")
      expect(subject.client.secret).to eq("CLIENT_SECRET")
      expect(subject.client.options[:authorize_params][:scope]).to eq(:autenticacio_usuari)
      expect(subject.client.options[:authorize_params][:response_type]).to eq(:code)
      expect(subject.client.options[:authorize_params][:approval_prompt]).to eq(:auto)
      expect(subject.client.options[:authorize_params][:access_type]).to eq(:online)
    end

    it "has the correct token url" do
      expect(subject.client.options[:token_url]).to eq("https://identitats-pre.aoc.cat/o/oauth2/token")
    end

    it "has correct AccessToken params" do
      expect(subject.options.auth_token_params[:mode]).to eq(:query)
      expect(subject.options.auth_token_params[:param_name]).to eq("AccessToken")
    end

    it "has correct token_params" do
      expect(subject.token_params).to eq({ "client_id"=>"CLIENT_ID", "client_secret"=>"CLIENT_SECRET" })
    end

    it "has the correct user_info_path" do
      expect(subject.options.user_info_path).to eq("/serveis-rest/getUserInfo")
    end
  end

  describe "#callback_url" do
    it "is a combination of host, script name, and callback path" do
      expect(subject.callback_url).to eq("https://test.participa.gencat.cat/users/auth/idcat_mobil/callback")
    end
  end

  describe "#callback_phase" do
    let(:access_token) { instance_double(OAuth2::AccessToken, token: "test-token", expired?: false, expires?: false) }
    let(:logger) { instance_double(Logger, info: nil, debug: nil) }

    before do
      allow(OmniAuth).to receive(:logger).and_return(Logger.new(File::NULL))
      allow(strategy).to receive(:idcat_logger).and_return(logger)
      allow(strategy).to receive(:build_access_token).and_return(access_token)
      allow(strategy).to receive(:raw_info).and_return(raw_info_hash)
    end

    it "does not leak request params or session state to info logs" do
      env = Rack::MockRequest.env_for(
        "/users/auth/idcat_mobil/callback?code=secret-auth-code&state=secret-state-token",
        "rack.session" => { "omniauth.state" => "secret-state-token" }
      )
      strategy.instance_variable_set(:@env, env)

      info_messages = []
      allow(logger).to receive(:info) { |msg| info_messages << msg }
      expect(logger).to receive(:debug).with("In `callback_phase` with request params: #{strategy.request.params}")
      expect(logger).to receive(:debug).with(
        "Both should be equal otherwise a 'CSRF detected' error is raised: params state[secret-state-token] =? [secret-state-token] session state."
      )

      status, _headers, _body = subject.callback_phase

      expect(status).to eq(200)
      expect(info_messages).to eq(["[idcat_mobil] In `callback_phase` (state match: true)"])
      expect(info_messages.join("\n")).not_to include("secret-auth-code")
      expect(info_messages.join("\n")).not_to include("secret-state-token")
      expect(env["rack.session"]["omniauth.state"]).to be_nil
    end

    context "when state does not match session state" do
      it "logs state mismatch without leaking state values to info logs" do
        env = Rack::MockRequest.env_for(
          "/users/auth/idcat_mobil/callback?code=secret-auth-code&state=wrong-state",
          "rack.session" => { "omniauth.state" => "expected-session-state" }
        )
        strategy.instance_variable_set(:@env, env)

        info_messages = []
        allow(logger).to receive(:info) { |msg| info_messages << msg }
        expect(logger).to receive(:debug).with("In `callback_phase` with request params: #{strategy.request.params}")
        expect(logger).to receive(:debug).with(
          "Both should be equal otherwise a 'CSRF detected' error is raised: params state[wrong-state] =? [expected-session-state] session state."
        )

        subject.callback_phase

        expect(env["omniauth.error.type"]).to eq(:csrf_detected)
        expect(info_messages).to eq(["[idcat_mobil] In `callback_phase` (state match: false)"])
        expect(info_messages.join("\n")).not_to include("secret-auth-code")
        expect(info_messages.join("\n")).not_to include("wrong-state")
        expect(info_messages.join("\n")).not_to include("expected-session-state")
      end
    end

    context "when state is missing from both request params and session" do
      it "reports state match as false and triggers csrf_detected" do
        env = Rack::MockRequest.env_for(
          "/users/auth/idcat_mobil/callback?code=secret-auth-code",
          "rack.session" => {}
        )
        strategy.instance_variable_set(:@env, env)

        info_messages = []
        allow(logger).to receive(:info) { |msg| info_messages << msg }

        subject.callback_phase

        expect(env["omniauth.error.type"]).to eq(:csrf_detected)
        expect(info_messages).to eq(["[idcat_mobil] In `callback_phase` (state match: false)"])
        expect(info_messages.join("\n")).not_to include("secret-auth-code")
      end
    end

    context "when state param is not a string" do
      it "reports state match as false without raising and triggers csrf_detected" do
        env = Rack::MockRequest.env_for(
          "/users/auth/idcat_mobil/callback?code=secret-auth-code&state[]=expected-session-state",
          "rack.session" => { "omniauth.state" => "expected-session-state" }
        )
        strategy.instance_variable_set(:@env, env)

        info_messages = []
        allow(logger).to receive(:info) { |msg| info_messages << msg }

        subject.callback_phase

        expect(env["omniauth.error.type"]).to eq(:csrf_detected)
        expect(info_messages).to eq(["[idcat_mobil] In `callback_phase` (state match: false)"])
        expect(info_messages.join("\n")).not_to include("secret-auth-code")
        expect(info_messages.join("\n")).not_to include("expected-session-state")
      end
    end
  end

  describe "#raw_info" do
    let(:access_token) { instance_double(OAuth2::AccessToken, token: "test-token") }
    let(:response) { instance_double(OAuth2::Response, status: 200, headers: {}, body: "response body", parsed: raw_info_hash) }
    let(:logger) { instance_double(Logger, info: nil, debug: nil) }

    it "logs the response, returns user information, and logs out" do
      allow(strategy).to receive(:idcat_logger).and_return(logger)
      expect(access_token).to receive(:get).with("/serveis-rest/getUserInfo").ordered.and_return(response)
      expect(access_token).to receive(:get).with("https://identitats-pre.aoc.cat/o/oauth2/logout?token=test-token").ordered
      expect(logger).to receive(:info).with("[idcat_mobil] getUserInfo response status: 200")
      expect(logger).to receive(:debug).with('getUserInfo response status/headers/body: [200, {}, "response body"]')

      expect(subject.raw_info).to eq(raw_info_hash)
    end

    it "returns cached user information when the token has no response" do
      allow(strategy).to receive(:idcat_logger).and_return(logger)
      expect(access_token).to receive(:get).with("/serveis-rest/getUserInfo").once.and_return(response)
      expect(access_token).to receive(:get).with("https://identitats-pre.aoc.cat/o/oauth2/logout?token=test-token").once
      expect(logger).to receive(:info).with("[idcat_mobil] Access token response.status was: unavailable")
      expect(logger).to receive(:debug).with("Access token response was: ")

      expect(subject.raw_info).to eq(raw_info_hash)
      expect(subject.raw_info).to equal(raw_info_hash)
    end

    context "when the access token exposes a response" do
      let(:access_token) { double("AccessToken", token: "test-token", response:) }

      it "logs its status when returning cached user information" do
        allow(strategy).to receive(:idcat_logger).and_return(logger)
        expect(access_token).to receive(:get).with("/serveis-rest/getUserInfo").once.and_return(response)
        expect(access_token).to receive(:get).with("https://identitats-pre.aoc.cat/o/oauth2/logout?token=test-token").once
        expect(logger).to receive(:info).with("[idcat_mobil] Access token response.status was: 200")
        expect(logger).to receive(:debug).with("Access token response was: #{response}")

        expect(subject.raw_info).to eq(raw_info_hash)
        expect(subject.raw_info).to equal(raw_info_hash)
      end
    end
  end

  describe "uid" do
    before do
      allow(strategy).to receive(:raw_info).and_return(raw_info_hash)
    end

    it "returns the identifier" do
      expect(subject.uid).to eq(uid["identifier"])
    end
  end

  describe "info" do
    before do
      allow(strategy).to receive(:raw_info).and_return(raw_info_hash)
    end

    it "returns the set of info fields" do
      h= keys_to_sym(info)
      h[:country_code]= h.delete(:countryCode)
      expect(subject.info).to eq(h)
    end
  end

  describe "extra" do
    before do
      allow(strategy).to receive(:raw_info).and_return(raw_info_hash)
    end

    it "returns the set of info fields" do
      h= keys_to_sym(extra)
      h[:identifier_type]= h.delete(:identifierType)
      h[:assurance_level]= h.delete(:assuranceLevel)
      expect(subject.extra).to eq(h)
    end
  end

  def keys_to_sym(hash)
    new_hash = {}
    hash.each_pair do |key, value|
      new_hash[key.to_sym]= value
    end
    new_hash
  end
end
