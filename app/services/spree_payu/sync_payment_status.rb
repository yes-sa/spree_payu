# frozen_string_literal: true

module SpreePayu
  # Applies PayU's current status to the order's newest unpaid PayU payment.
  # Used when the buyer returns from PayU (continueUrl) - it also covers a
  # local setup where PayU cannot reach notifyUrl - and by the expiry job.
  class SyncPaymentStatus
    def self.call(order:)
      new(order: order).call
    end

    def initialize(order:)
      @order = order
    end

    # @return [Boolean] whether a PayU status was applied
    def call
      payment = pending_payu_payment
      return false unless payment

      payu_order_id = payment.payu&.token
      return false if payu_order_id.blank?
      return false if payment.completed?

      gateway = payment.payment_method
      order_data = FetchOrder.call(gateway: gateway, payu_order_id: payu_order_id)
      return false unless order_data

      verified = gateway.verify_transaction(
        order_data[:status],
        payment,
        order_data[:total_amount],
        order_data[:currency_code],
        payu_order_id
      )

      OrderRefresh.call(order) if verified
      verified
    end

    private

    attr_reader :order

    def pending_payu_payment
      order.payments
           .where(status: SpreePayu.config.awaiting_statuses)
           .reorder(id: :desc)
           .find { |payment| payment.payment_method.is_a?(::Spree::Gateway::Payu) && payment.payu&.token.present? }
    end
  end
end
