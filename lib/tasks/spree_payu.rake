namespace :spree_payu do
  namespace :metadata do
    desc 'Copies PayU data of existing payments into metadata["payu"] and the PayU order id into response_code: ' \
         '5.x custom fields payu.token/payment_url/pay_method, and the older top-level keys of the former ' \
         'public_metadata. Re-runnable; prints counts only.'
    task backfill: :environment do
      payu_method_ids = Spree::PaymentMethod.unscoped.where(type: SpreePayu::PAYMENT_METHOD_CLASS_NAMES).pluck(:id)
      keys = PayuMetafield::ALL.map(&:key)
      definitions = Spree::CustomFieldDefinition.unscoped.where(
        resource_type: 'Spree::Payment', namespace: PayuMetafield::NAMESPACE, key: keys
      ).index_by(&:id)

      # payment id => { key => value } from the 5.x custom fields
      from_custom_fields = Hash.new { |hash, id| hash[id] = {} }
      if definitions.any?
        Spree::CustomField.unscoped.where(custom_field_definition_id: definitions.keys, resource_type: 'Spree::Payment').
          find_each do |field|
          next if field.value.blank?

          from_custom_fields[field.resource_id][definitions[field.custom_field_definition_id].key] = field.value.to_s.strip
        end
      end

      top_level = keys.map { |key| "spree_payments.metadata ? #{ActiveRecord::Base.connection.quote(key)}" }.join(' OR ')
      with_top_level_keys = Spree::Payment.unscoped.where(payment_method_id: payu_method_ids).where(top_level).pluck(:id)

      counts = Hash.new(0)
      (from_custom_fields.keys | with_top_level_keys).each do |payment_id|
        payment = Spree::Payment.unscoped.find_by(id: payment_id, payment_method_id: payu_method_ids)
        next counts[:skipped] += 1 if payment.nil?

        metadata = payment.metadata.to_h.deep_stringify_keys
        legacy = keys.each_with_object({}) do |key, hash|
          value = metadata[key]
          hash[key] = value.strip if value.is_a?(String) && value.strip.present?
        end
        # A custom field (5.x metafield) is newer than a public_metadata copy.
        values = legacy.merge(from_custom_fields.fetch(payment_id, {}))
        # A value already in metadata["payu"] wins: it was written after the migration.
        stored = metadata.fetch(PayuMetafield::NAMESPACE, {}).to_h
        missing = values.reject { |key, _| stored[key].present? }

        Spree::Payment.transaction do
          PayuMetafield.write(payment, missing) if missing.any?
          token = values[PayuMetafield::TOKEN.key]
          if token.present? && payment.response_code.blank?
            payment.update_columns(response_code: token)
            counts[:response_codes] += 1
          end
        end
        counts[missing.any? ? :copied : :already_present] += 1
      rescue ActiveRecord::ActiveRecordError => e
        counts[:failed] += 1
        warn "payment id=#{payment_id} failed => #{e.class}"
      end

      puts "copied #{counts[:copied]}, already present #{counts[:already_present]}, " \
           "response codes set #{counts[:response_codes]}, skipped #{counts[:skipped]}, failed #{counts[:failed]}"
    end
  end

  desc 'Cancels placed PayU orders still unpaid after TTL hours (default 168) unless PayU reports money ' \
       'arriving. Same rules as 5.x payu:expire_unpaid_orders.'
  task :expire_unpaid_orders, [:ttl_hours] => :environment do |_t, args|
    ttl = (args[:ttl_hours] || ENV.fetch('PAYU_UNPAID_ORDER_TTL_HOURS', 168)).to_i.hours
    result = SpreePayu::ExpireUnpaidOrders.call(ttl: ttl)
    puts "checked #{result[:checked]}, canceled #{result[:canceled]}, in flight #{result[:in_flight]}, failed #{result[:failed]}"
  end
end
