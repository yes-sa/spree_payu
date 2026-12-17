# frozen_string_literal: true

module SpreePayu
  # Processes a PayU notification that came through Spree's generic payment
  # webhook endpoint (POST /api/v3/webhooks/payments/:payment_method_id), which
  # answers PayU at once. The comeback route processes synchronously instead.
  class ProcessNotificationJob < (defined?(Spree::BaseJob) ? Spree::BaseJob : ActiveJob::Base)
    class PayuUnavailable < StandardError; end

    queue_as :default
    retry_on PayuUnavailable, wait: :polynomially_longer, attempts: 10

    def perform(raw_body, signature_header)
      status = SpreePayu::ProcessNotification.call(raw_body: raw_body, signature_header: signature_header)
      raise PayuUnavailable, 'PayU could not be reached' if status == :service_unavailable

      status
    end
  end
end
