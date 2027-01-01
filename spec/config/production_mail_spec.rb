# typed: false
# frozen_string_literal: true

require "spec_helper"

# The rehearsal server sends to a mail sink that has no login. net-smtp raises
# "SMTP-AUTH requested but missing user name" if it is asked to authenticate without a username.
describe "Production mail settings" do # rubocop:disable RSpec/DescribeClass
  let(:config) { Rails::Application::Configuration.new(Rails.root) }

  around do |example|
    url_options = Morph::Application.default_url_options
    example.run
  ensure
    Morph::Application.default_url_options = url_options
  end

  def smtp_settings(env)
    stub_const("ENV", ENV.to_h.except("SMTP_USERNAME", "SMTP_PASSWORD").merge(env))
    application = Struct.new(:config).new(config)
    allow(Rails.application).to receive(:configure) { |&block| application.instance_eval(&block) }
    load Rails.root.join("config/environments/production.rb").to_s
    config.action_mailer.smtp_settings
  end

  it "doesn't authenticate when there is no username" do
    expect(smtp_settings({})[:authentication]).to be_nil
  end

  it "authenticates when there is a username" do
    settings = smtp_settings("SMTP_USERNAME" => "placeholder", "SMTP_PASSWORD" => "placeholder")
    expect(settings).to include(user_name: "placeholder", authentication: :plain)
  end
end
