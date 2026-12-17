# frozen_string_literal: true

ENV['RAILS_ENV'] = 'test'

require File.expand_path('dummy/config/environment.rb', __dir__)

require 'rspec/rails'
require 'database_cleaner/active_record'
require 'factory_bot'
require 'ffaker'
require 'webmock/rspec'

require 'spree/testing_support/factories'
require 'spree/testing_support/store'
require 'spree/testing_support/preferences'
require 'spree/api/testing_support/factories'
require 'spree/api/testing_support/v3/base'
require 'spree_payu/testing_support/factories'

# No request ever leaves for PayU: every PayU call in this suite is stubbed.
WebMock.disable_net_connect!(allow_localhost: true)

Dir[File.join(__dir__, 'support/**/*.rb')].sort.each { |f| require f }

RSpec.configure do |config|
  config.disable_monkey_patching!
  config.order = :random
  config.infer_spec_type_from_file_location!
  config.use_transactional_fixtures = false

  config.include FactoryBot::Syntax::Methods
  config.include Spree::TestingSupport::Preferences
  config.include ActiveSupport::Testing::TimeHelpers
  config.include ActiveJob::TestHelper

  config.before(:suite) do
    DatabaseCleaner.clean_with(:truncation)
  end

  config.before do |example|
    DatabaseCleaner.strategy = example.metadata[:truncation] ? :truncation : :transaction
    DatabaseCleaner.start
  end

  config.after do
    DatabaseCleaner.clean
  end

  # Every payment method in the shop is offered only with the delivery methods
  # listed in its delivery_method_ids (SpreePayu::PaymentMethodDecorator), which
  # Spree also checks when a payment is created. Specs about anything else
  # create payments freely; specs tagged :availability exercise the rule.
  config.before do |example|
    next if example.metadata[:availability]

    allow_any_instance_of(Spree::Payment).to receive(:payment_method_available_for_order)
  end
end
