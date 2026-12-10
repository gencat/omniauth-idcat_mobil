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

  describe "logging" do
    let(:log_output) { StringIO.new }

    before do
      user_info_response = instance_double("Response", status: 200, parsed: raw_info_hash, body: raw_info_hash.to_s, headers: {})
      allow(access_token).to receive(:token).and_return("SECRET_ACCESS_TOKEN")
      allow(access_token).to receive(:get).with("/serveis-rest/getUserInfo").and_return(user_info_response)
      allow(access_token).to receive(:get).with(%r{/o/oauth2/logout})
    end

    def log_with_level(level)
      strategy.instance_variable_set(:@idcat_logger, Logger.new(log_output, level: level))
    end

    describe "#raw_info" do
      it "returns the parsed getUserInfo response" do
        expect(subject.raw_info).to eq(raw_info_hash)
      end

      it "logs the response status at debug level" do
        log_with_level(Logger::DEBUG)
        subject.raw_info

        expect(log_output.string).to include("getUserInfo response status: 200")
      end

      it "does not log at info level" do
        log_with_level(Logger::INFO)
        subject.raw_info

        expect(log_output.string).to be_empty
      end

      it "does not log personal data nor the access token" do
        log_with_level(Logger::DEBUG)
        2.times { subject.raw_info }

        [uid["identifier"], info["email"], info["name"], "SECRET_ACCESS_TOKEN"].each do |sensitive|
          expect(log_output.string).not_to include(sensitive)
        end
      end
    end

    describe "#callback_phase" do
      before do
        log_with_level(Logger::DEBUG)
        request = instance_double("Rack::Request", params: { "code" => "SECRET_CODE", "state" => "SECRET_STATE" })
        allow(strategy).to receive_messages(
          request: request,
          session: { "omniauth.state" => "SECRET_STATE" },
          build_access_token: access_token,
          env: {}
        )
        allow(access_token).to receive_messages(expires?: false, expired?: false)
        allow(strategy).to receive(:call_app!)
      end

      it "does not log the request params" do
        subject.callback_phase

        expect(log_output.string).not_to include("SECRET_CODE")
        expect(log_output.string).not_to include("SECRET_STATE")
        expect(log_output.string).to include("params state matches session state (otherwise 'CSRF detected' is raised): true")
      end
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
