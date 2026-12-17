# frozen_string_literal: true

module SpreePayu
  # PayU notifications (notifyUrl). The path is the one 5.x registered with
  # every PayU order, /gateway/payu/comeback/:gateway_id/:order_id, so
  # notifications for orders placed before the switch keep arriving here.
  #
  # Synchronous on purpose: PayU learns from the status code whether to retry
  # (401 bad signature, 503 PayU unreachable, 422 unknown order).
  class NotificationsController < ActionController::API
    def create
      status = SpreePayu::ProcessNotification.call(
        raw_body: request.raw_post,
        signature_header: request.headers['OpenPayU-Signature']
      )

      head status
    end
  end
end
