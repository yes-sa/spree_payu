# encoding: UTF-8
require_relative 'lib/spree_payu/version.rb'

Gem::Specification.new do |s|
  s.platform    = Gem::Platform::RUBY
  s.name        = 'spree_payu'
  s.version     = SpreePayuGateway.version
  s.summary     = 'PayU payment gateway for Spree'
  s.description = 'PayU payment gateway for Spree 6 (PayU, BLIK, PayU installments, PayPo)'
  s.required_ruby_version = '>= 3.3'
  s.license     = 'BSD-3-Clause'

  s.metadata = {
    "bug_tracker_uri"   => "https://github.com/cloudsailor/spree_payu/issues",
    "changelog_uri"     => "https://github.com/cloudsailor/spree_payu/releases/tag/#{s.version}",
    "source_code_uri"   => "https://github.com/cloudsailor/spree_payu/tree/#{s.version}",
  }

  s.authors           = ['Cloud Sailor']
  s.email             = 'support@cloudsailor.com'
  s.homepage          = 'https://github.com/cloudsailor/spree_payu'

  s.files        = Dir['CHANGELOG', 'README.md', 'LICENSE', 'lib/**/*', 'app/**/*', 'config/**/*', 'docs/**/*']
  s.require_path = 'lib'
  s.requirements << 'none'

  s.add_dependency 'bigdecimal'
  s.add_dependency 'faraday', '>= 2.0'

  spree_version = '~> 6.1'
  s.add_dependency 'spree_api', spree_version
  s.add_dependency 'spree_core', spree_version
end
