# A payment seen through the PayU integration. Reads and writes the PayU data
# kept on the payment and owns the rule for when the pay method is final.
class PayuPayment
  # Statuses on which PayU knows the final pay method
  TERMINAL_STATUSES = %w[COMPLETED CANCELED].freeze

  def initialize(payment)
    @payment = payment
  end

  def token
    PayuMetafield::TOKEN.read_from(payment)
  end

  def payment_url
    PayuMetafield::PAYMENT_URL.read_from(payment)
  end

  def pay_method
    PayuMetafield::PAY_METHOD.read_from(payment)
  end

  # Whether PayU already holds an order for this payment.
  def registered?
    token.present? && payment_url.present?
  end

  # Stores what PayU returned when the order was registered. The PayU order id
  # also becomes the payment's response_code, the gateway reference Spree 6 and
  # its Admin API show for a payment.
  def register(token:, payment_url:)
    PayuMetafield.write(payment, PayuMetafield::TOKEN.key => token, PayuMetafield::PAYMENT_URL.key => payment_url)
    payment.update_columns(response_code: token) if token.present? && payment.persisted? && payment.response_code.blank?
    self
  end

  # What 5.x kept in private_metadata after a notification: PayU's order id,
  # currency and amount (in hundredths), at the top level of the metadata.
  def record_settlement(order_id:, currency:, amount:)
    return unless payment.persisted?

    payment.class.transaction do
      fresh = payment.class.unscoped.lock.where(id: payment.id).pick(:metadata).to_h.deep_stringify_keys
      payment.update_columns(metadata: fresh.merge('order_id' => order_id, 'currency' => currency, 'amount' => amount))
    end
  end

  # Copies the 5.x custom fields (payu.token, payu.payment_url, payu.pay_method)
  # of a payment not yet moved by spree_payu:metadata:backfill into metadata, and
  # the PayU order id into response_code. Values already in metadata win.
  def adopt_legacy_custom_fields!
    return self unless payment.persisted? && payment.respond_to?(:get_custom_field)

    stored = payment.metadata.to_h.deep_stringify_keys.fetch(PayuMetafield::NAMESPACE, {}).to_h
    legacy = PayuMetafield::ALL.each_with_object({}) do |field, values|
      value = payment.get_custom_field(field.full_key)&.value
      values[field.key] = value.to_s.strip if value.present? && stored[field.key].blank?
    end
    PayuMetafield.write(payment, legacy) if legacy.any?
    token = legacy[PayuMetafield::TOKEN.key]
    payment.update_columns(response_code: token) if token.present? && payment.response_code.blank?
    self
  end

  # Fetches the pay method from PayU when none is stored, or when this is the
  # notification carrying the final one. A bookkeeping failure here must never
  # stop the transaction from being verified.
  def refresh_pay_method(payu_status)
    return unless refresh_pay_method?(payu_status)

    PayuMetafield::PAY_METHOD.write_to(payment, fetch_pay_method)
  rescue StandardError => e
    report(e)
  end

  private

  attr_reader :payment

  def refresh_pay_method?(payu_status)
    return false if token.blank?
    return true if pay_method.blank?

    payment.status == 'checkout' && TERMINAL_STATUSES.include?(payu_status)
  end

  def fetch_pay_method
    payment.payment_method.fetch_transaction_pay_method(token)
  end

  def report(error)
    if defined?(SpreePayu) && SpreePayu.respond_to?(:report)
      SpreePayu.report(error, payment_id: payment.try(:id))
    elsif defined?(Sentry)
      Sentry.capture_exception(error)
    end
  end
end
