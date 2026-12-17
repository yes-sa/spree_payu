# frozen_string_literal: true

module SpreePayu
  # Where to send the buyer for a payment (5.x Verona::Checkout::GatewayRedirect).
  module GatewayRedirect
    module_function

    def external_gateway?(payment_method)
      payment_method.is_a?(::Spree::Gateway::Payu)
    end

    def redirect_url(payment)
      return if payment.blank?
      return unless external_gateway?(payment.payment_method)

      payment.payu.payment_url.presence
    end

    def awaiting_external_completion?(order)
      order.payments.where(status: SpreePayu.config.awaiting_statuses).any? do |payment|
        external_gateway?(payment.payment_method) && !payment.completed?
      end
    end

    # The order's newest PayU payment still waiting for the buyer.
    def awaiting_payment(order)
      order.payments.where(status: SpreePayu.config.awaiting_statuses).reorder(:id).reverse.find do |payment|
        external_gateway?(payment.payment_method)
      end
    end
  end
end
