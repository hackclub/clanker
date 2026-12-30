ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"

# Tests never use the real keys, so they can't message anyone. The ones about Slack and Loops bring their own.
SlackBot.define_singleton_method(:token) { nil }
Loops.define_singleton_method(:setting) { |_name| nil }

module ActiveSupport
  class TestCase
    # Run tests in parallel with specified workers
    parallelize(workers: :number_of_processors)

    # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
    fixtures :all

    # Add more helper methods to be used by all tests here...
  end
end
