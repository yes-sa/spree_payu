# frozen_string_literal: true

module SpreePayu
  # The PayU page for a placed order's payment, for the storefront to send the
  # buyer to right after placing the order (5.x CompleteConfirmOrder's redirect
  # after commit). Registers the payment at PayU when that did not happen while
  # the order was placed (PayU unreachable then), so a second request gets the
  # same PayU order back, never a new one.
  class PaymentRedirect
    Result = Data.define(:success, :redirect_url, :error)

    def self.call(order:)
      new(order: order).call
    end

    def initialize(order:)
      @order = order
    end

    def call
      payment = GatewayRedirect.awaiting_payment(order)
      return failure(:no_awaiting_payment) if payment.nil?

      url = RegisterPayment.call(payment: payment) || GatewayRedirect.redirect_url(payment.reload)
      return failure(:payment_redirect_missing) if url.blank?

      Result.new(success: true, redirect_url: url, error: nil)
    end

    private

    attr_reader :order

    def failure(error)
      Result.new(success: false, redirect_url: nil, error: error)
    end
  end
end
