# frozen_string_literal: true

module SpreePayu
  # Cancels placed PayU orders that were never paid, so their stock is released
  # (5.x ExpireUnpaidPayuOrdersJob). Before canceling, PayU is asked about every
  # live PayU payment: money that may still arrive (or did) syncs the payment
  # instead, and PayU being unreachable leaves the order for the next run.
  class ExpireUnpaidOrders
    # PayU statuses that mean money may still arrive or already did.
    PAID_OR_PAYING_STATUSES = %w[COMPLETED WAITING_FOR_CONFIRMATION].freeze

    def self.call(ttl:)
      new(ttl: ttl).call
    end

    def initialize(ttl:)
      @ttl = ttl
    end

    # @return [Hash{Symbol => Integer}] counts
    def call
      counts = Hash.new(0)

      expirable_orders.find_each do |order|
        counts[:checked] += 1
        if payment_in_flight?(order)
          counts[:in_flight] += 1
        elsif CancelUnpaid.call(order: order.reload)
          counts[:canceled] += 1
        end
      rescue StandardError => e
        counts[:failed] += 1
        SpreePayu.report(e, order_id: order.id)
      end

      counts
    end

    private

    attr_reader :ttl

    def expirable_orders
      payu_payment_order_ids = ::Spree::Payment.joins(:payment_method).
                               where(Spree::PaymentMethod.table_name => { type: 'Spree::Gateway::Payu' }).
                               select(:order_id)

      ::Spree::Order.complete.
        where.not(status: 'canceled').
        where.not(payment_status: 'paid').
        where(completed_at: ..ttl.ago).
        where(id: payu_payment_order_ids)
    end

    # True when PayU is unreachable (retry next run) or reports money may have
    # arrived, in which case the payment is synced instead of the order canceled.
    def payment_in_flight?(order)
      order.payments.valid.any? do |payment|
        next false unless payment.payment_method.is_a?(::Spree::Gateway::Payu) && payment.payu.token.present?

        order_data = FetchOrder.call(gateway: payment.payment_method, payu_order_id: payment.payu.token)
        next true unless order_data

        paying = PAID_OR_PAYING_STATUSES.include?(order_data[:status])
        SyncPaymentStatus.call(order: order) if paying
        paying
      end
    end
  end
end
