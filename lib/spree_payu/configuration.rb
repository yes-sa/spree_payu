module SpreePayu
  # Host-level settings. Every value is optional: without them the gem uses the
  # payment method preferences, as it always did.
  #
  #   SpreePayu.configure do |config|
  #     config.return_base_url = ->(payment_method) { ENV['PAYU_RETURN_URL'] }
  #     config.notify_base_url = ->(payment_method) { ENV['PAYU_RETURN_STATUS_URL'] }
  #   end
  class Configuration
    # Base URL of the storefront the buyer comes back to (continueUrl).
    # A callable taking the payment method, or nil to use preferred_return_url.
    attr_accessor :return_base_url

    # Base URL PayU posts notifications to (notifyUrl).
    # A callable taking the payment method, or nil to use preferred_return_status_url.
    attr_accessor :notify_base_url

    # Statuses of a payment still waiting for the buyer to pay at PayU.
    attr_accessor :awaiting_statuses

    def initialize
      @return_base_url = nil
      @notify_base_url = nil
      @awaiting_statuses = %w[checkout pending].freeze
    end

    def resolve_return_base_url(payment_method)
      resolve(return_base_url, payment_method).presence || payment_method.preferred_return_url
    end

    def resolve_notify_base_url(payment_method)
      resolve(notify_base_url, payment_method).presence || payment_method.preferred_return_status_url
    end

    private

    def resolve(setting, payment_method)
      setting.respond_to?(:call) ? setting.call(payment_method) : setting
    end
  end
end
