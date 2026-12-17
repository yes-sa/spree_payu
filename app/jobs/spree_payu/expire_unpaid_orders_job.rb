# frozen_string_literal: true

module SpreePayu
  # Active Job wrapper of ExpireUnpaidOrders, for config/recurring.yml or any
  # scheduler (5.x ran ExpireUnpaidPayuOrdersJob every 10-60 minutes).
  class ExpireUnpaidOrdersJob < (defined?(Spree::BaseJob) ? Spree::BaseJob : ActiveJob::Base)
    queue_as :default

    def perform(ttl_hours = nil)
      hours = (ttl_hours || ENV.fetch('PAYU_UNPAID_ORDER_TTL_HOURS', 168)).to_i
      SpreePayu::ExpireUnpaidOrders.call(ttl: hours.hours)
    end
  end
end
