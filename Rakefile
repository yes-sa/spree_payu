require 'bundler'
Bundler::GemHelper.install_tasks

require 'rspec/core/rake_task'
require 'spree/testing_support/extension_rake'

RSpec::Core::RakeTask.new

# The dummy app runs on PostgreSQL in the database named here (spec/dummy/config/database.yml).
DUMMY_DATABASE = ENV.fetch('SPREE_PAYU_TEST_DB', 'spree6_payu_test')

task :default do
  Rake::Task[:test_app].invoke if Dir['spec/dummy'].empty?
  Rake::Task[:spec].invoke
end

desc 'Generates a Spree 6 dummy app for testing'
task :test_app do
  ENV['LIB_NAME'] = 'spree_payu'
  ENV['DB'] ||= 'postgres'
  ENV['NO_MIGRATE'] = '1'
  Rake::Task['extension:test_app'].invoke

  dummy = File.join(__dir__, 'spec/dummy')
  database_yml = File.join(dummy, 'config/database.yml')
  config = File.read(database_yml).gsub(/database: spree_payu_spree_\w+(<%= ENV\['TEST_ENV_NUMBER'\] %>)?/, "database: #{DUMMY_DATABASE}")
  File.write(database_yml, config)

  bundle_env = { 'BUNDLE_GEMFILE' => File.expand_path('Gemfile', __dir__), 'RAILS_ENV' => 'test' }
  Dir.chdir(dummy) do
    system(bundle_env, 'bundle exec rails db:drop db:create db:migrate') || raise('Failed to set up the dummy app database')
  end
end
