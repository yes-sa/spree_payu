# frozen_string_literal: true

module SpreePayu
  # Handles one PayU notification (POST to notifyUrl). Returns the HTTP status
  # to answer with; PayU retries every notification that does not get a 2xx.
  #
  # Order of checks (5.x gem controller + Verona's controller decorator):
  #   1. No orderId in the body -> 422.
  #   2. No payment holds that PayU order -> 422 (reported).
  #   3. OpenPayU-Signature must be valid (hash of the raw body + second key),
  #      otherwise 401. A missing second key fails closed.
  #   4. PayU retries and also sends duplicates, so a payment that already left
  #      checkout/pending is acknowledged with 200 and left alone.
  #   5. The body is never trusted: status, totalAmount and currencyCode are
  #      fetched from PayU (server to server). PayU unreachable -> 503, so PayU
  #      retries.
  #   6. The pay method is refreshed, the status applied
  #      (Spree::Gateway::Payu#verify_transaction) and the order's payment
  #      status written -> 200, or 422 when the status could not be applied.
  class ProcessNotification
    def self.call(raw_body:, signature_header:)
      new(raw_body: raw_body, signature_header: signature_header).call
    end

    def initialize(raw_body:, signature_header:)
      @raw_body = raw_body.to_s
      @signature_header = signature_header
    end

    # @return [Symbol] the HTTP status
    def call
      return :unprocessable_content if payu_order_id.blank?

      payment = Spree::Payment.find_by_payu_token(payu_order_id)
      if payment.nil?
        SpreePayu.report_message("Payment not found for order: #{payu_order_id}")
        return :unprocessable_content
      end

      return :unauthorized unless valid_signature?(payment)
      return :ok unless syncable?(payment)

      payu_order = SpreePayu::FetchOrder.call(gateway: payment.payment_method, payu_order_id: payu_order_id)
      return :service_unavailable unless payu_order && payu_order[:status].present?

      payment.payu.refresh_pay_method(payu_order[:status])

      verified = payment.payment_method.verify_transaction(
        payu_order[:status], payment, payu_order[:total_amount], payu_order[:currency_code], payu_order_id
      ) && SpreePayu::OrderRefresh.call(payment.reload.order)

      verified ? :ok : :unprocessable_content
    end

    private

    attr_reader :raw_body, :signature_header

    def notification
      @notification ||= JSON.parse(raw_body)
    rescue JSON::ParserError
      @notification = {}
    end

    def payu_order_id
      @payu_order_id ||= notification.is_a?(Hash) ? notification.dig('order', 'orderId').presence : nil
    end

    def syncable?(payment)
      SpreePayu.config.awaiting_statuses.include?(payment.status)
    end

    def valid_signature?(payment)
      result = SpreePayu::NotificationSignature.call(
        header: signature_header,
        raw_body: raw_body,
        second_key: payment.payment_method.preferred_payu_second_key
      )
      Rails.logger.info(
        "[spree_payu] comeback signature valid=#{result.valid?} reason=#{result.reason} " \
        "algorithm=#{result.algorithm.inspect} payment_id=#{payment.id}"
      )
      result.valid?
    end
  end
end
