ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"

expected_test_database = ActiveRecord::Base.connection_db_config.database
actual_test_database = ActiveRecord::Base.connection.select_value("SELECT current_database()")
unless expected_test_database.match?(/\Arutahoy_test(?:_[a-z0-9_]+)?\z/) && actual_test_database == expected_test_database
  raise "Base de test insegura: configurada=#{expected_test_database.inspect}, conectada=#{actual_test_database.inspect}"
end

module ActiveSupport
  class TestCase
    # Run tests in parallel with specified workers
    parallelize(workers: :number_of_processors)

    # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
    fixtures :all

    # Add more helper methods to be used by all tests here...
  end
end
