# frozen_string_literal: true

module SpreePayu
  # Spree 5's `order.update_with_updater!` after a payment changed: Spree 6
  # recomputes the order from payment events, which may run in a background
  # job; PayU's notification needs the order's payment_total and
  # payment_status current when it answers, so they are written here at once.
  module OrderRefresh
    def self.call(order)
      return true if order.nil?

      order.refresh_payment_total!
      order.update_statuses! if order.respond_to?(:update_statuses!) && order.completed?
      true
    end
  end
end
