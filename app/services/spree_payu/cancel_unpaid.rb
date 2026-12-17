# frozen_string_literal: true

module SpreePayu
  # PayU orders are placed before the buyer pays, which takes the stock. When
  # the payment never happens (abandoned PayU page, CANCELED, expiry) this
  # cancels the order so the stock goes back. Never touches an order with a
  # completed payment. (5.x Verona::Orders::CancelUnpaid.)
  class CancelUnpaid
    NOTE = 'Unpaid gateway order'

    def self.call(order:, only_without_live_payments: false)
      new(order: order, only_without_live_payments: only_without_live_payments).call
    end

    def initialize(order:, only_without_live_payments: false)
      @order = order
      @only_without_live_payments = only_without_live_payments
    end

    # @return [Boolean] true when the order was canceled
    def call
      cancelable = order.with_lock { cancelable? }
      return false unless cancelable

      Spree.order_cancel_workflow.call(order: order, note: NOTE, notify_customer: true).success?
    end

    private

    attr_reader :order, :only_without_live_payments

    def cancelable?
      return false unless order.completed? && !order.canceled?
      return false if order.payment_status == 'paid'
      return false if order.payments.where(status: 'completed').exists?
      return false if only_without_live_payments && order.payments.valid.exists?

      true
    end
  end
end
