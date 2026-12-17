# frozen_string_literal: true

module SpreePayu
  # Registers a payment at PayU exactly once. A payment that already has a PayU
  # token and payment URL is returned as is, so double submits and retries never
  # create a second PayU order for the same payment. Returns the payment URL, or
  # nil when PayU refused.
  #
  # Must run outside a DB transaction: it makes an HTTP call, and a rollback
  # after it would leave an orphan order at PayU.
  class RegisterPayment
    def self.call(payment:)
      new(payment: payment).call
    end

    def initialize(payment:)
      @payment = payment
    end

    def call
      fresh = ::Spree::Payment.find(payment.id)
      return fresh.payu.payment_url if fresh.payu.registered?

      gateway = fresh.payment_method
      return unless gateway.is_a?(::Spree::Gateway::Payu)

      order = fresh.order
      return if order.blank?

      gateway.register_order(order, fresh.id, gateway.id)
      ::Spree::Payment.find(payment.id).payu.payment_url.presence
    end

    private

    attr_reader :payment
  end
end
