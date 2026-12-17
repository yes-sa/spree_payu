require 'bigdecimal'
require 'faraday'
require 'spree_core'
require 'spree_api'
require 'spree_payu/version'
require 'spree_payu/configuration'
require 'spree_payu/engine'

module SpreePayu
  # PayU payment methods (STI types kept from Spree 5, the rows in
  # spree_payment_methods carry these names).
  PAYMENT_METHOD_CLASS_NAMES = %w[
    Spree::Gateway::Payu
    Spree::Gateway::PayuInstallment
    Spree::Gateway::Paypo
  ].freeze

  class << self
    def config
      @config ||= Configuration.new
    end

    def configure
      yield config
    end

    # Reports a handled error the way the host reports errors. Sentry stays
    # optional: the gem only uses it when the host app has it loaded.
    def report(error, **context)
      Rails.error.report(error, handled: true, context: context, source: 'spree_payu')
      Sentry.capture_exception(error, extra: context) if defined?(Sentry) && Sentry.respond_to?(:capture_exception)
    end

    def report_message(message, **context)
      Rails.logger.warn("[spree_payu] #{message} #{context.inspect}")
      Sentry.capture_message(message, extra: context) if defined?(Sentry) && Sentry.respond_to?(:capture_message)
    end
  end
end

# Kept for the gemspec and code that reads the old constant.
module SpreePayuGateway
end
