# frozen_string_literal: true

$LOAD_PATH.unshift File.expand_path("../lib", __dir__)

require "minitest/autorun"
require "active_support"
require "active_support/notifications"
require "railigent"
require_relative "support/fake_http_server"

module RailigentTestHelpers
  def setup
    super
    Railigent.reset_configuration!
    Railigent::Providers.reset_registry!
    Railigent::Providers::Mock.reset!
    Railigent::Tool.reset_registry!
  end

  def teardown
    Railigent::Tool.reset_registry!
    Railigent::Providers::Mock.reset!
    Railigent::Providers.reset_registry!
    Railigent.reset_configuration!
    super
  end
end

Minitest::Test.prepend(RailigentTestHelpers)
