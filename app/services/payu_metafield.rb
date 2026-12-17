# One piece of PayU data kept on a Spree::Payment. The instances below are the
# whole set, so an invalid key cannot be expressed in the first place.
#
# Spree 6 keeps a payment's provider data in its private `metadata` (custom
# fields on payments left the supported list in 6.1), so the values live under
# metadata['payu'][key]. The 5.x custom fields ("metafields") with the same
# `payu.<key>` names are copied there by `rake spree_payu:metadata:backfill`.
#
# Payments older still kept the values at the top level of public_metadata
# (`token`, `payment_url`, `pay_method`); Spree 6's ConsolidateMetadataColumns
# migration folds public_metadata into `metadata`, so they are read from the top
# level of metadata when the `payu` section has none.
class PayuMetafield
  NAMESPACE = 'payu'

  attr_reader :key, :name

  def initialize(key, name)
    @key = key
    @name = name
    freeze
  end

  TOKEN = new('token', 'Token')
  PAYMENT_URL = new('payment_url', 'Payment URL')
  PAY_METHOD = new('pay_method', 'Pay method')
  ALL = [TOKEN, PAYMENT_URL, PAY_METHOD].freeze

  private_class_method :new

  # The 5.x custom field key, eg. payu.token
  # @return [String]
  def full_key
    "#{NAMESPACE}.#{key}"
  end

  def read_from(payment)
    metadata = payment.metadata.to_h.with_indifferent_access
    section = metadata[NAMESPACE]
    value = section.to_h.with_indifferent_access[key] if section.respond_to?(:to_h)
    value.presence || legacy_value(metadata)
  end

  # The pre-metafield 5.x value (top level of the former public_metadata).
  def legacy_value(metadata)
    value = metadata[key]
    value.is_a?(String) ? value.strip.presence : nil
  end

  # Blank values are skipped, so an unknown pay method never wipes a stored one.
  def write_to(payment, value)
    return if value.blank?

    PayuMetafield.write(payment, key => value.to_s.strip)
  end

  # Merges values into metadata['payu'] under a row lock, so a concurrent write
  # to another metadata key (Spree records gateway errors there) is never lost.
  #
  # @param payment [Spree::Payment]
  # @param values [Hash{String => String}]
  def self.write(payment, values)
    values = values.to_h.transform_keys(&:to_s).compact_blank
    return if values.empty?

    merge = lambda do |current|
      current = current.to_h.deep_stringify_keys
      current.merge(NAMESPACE => current[NAMESPACE].to_h.merge(values))
    end

    unless payment.persisted?
      payment.metadata = merge.call(payment.metadata)
      return
    end

    payment.class.transaction do
      fresh = payment.class.unscoped.lock.where(id: payment.id).pick(:metadata)
      payment.update_columns(metadata: merge.call(fresh))
    end
  end
end
