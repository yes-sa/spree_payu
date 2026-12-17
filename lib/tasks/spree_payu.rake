namespace :spree_payu do
  namespace :metadata do
    desc 'Copies PayU data of existing payments (5.x custom fields payu.token/payment_url/pay_method) ' \
         'into payment metadata and the PayU order id into response_code. Re-runnable; prints counts only.'
    task backfill: :environment do
      payu_method_ids = Spree::PaymentMethod.unscoped.where(type: SpreePayu::PAYMENT_METHOD_CLASS_NAMES).pluck(:id)
      definitions = Spree::CustomFieldDefinition.unscoped.where(
        resource_type: 'Spree::Payment', namespace: PayuMetafield::NAMESPACE, key: PayuMetafield::ALL.map(&:key)
      ).index_by(&:id)

      counts = Hash.new(0)

      if definitions.empty?
        puts 'no payu.* custom field definitions on Spree::Payment, nothing to copy'
      else
        Spree::CustomField.unscoped.where(custom_field_definition_id: definitions.keys, resource_type: 'Spree::Payment').
          group_by(&:resource_id).each do |payment_id, fields|
          payment = Spree::Payment.unscoped.find_by(id: payment_id, payment_method_id: payu_method_ids)
          next counts[:skipped] += 1 if payment.nil?

          values = fields.each_with_object({}) do |field, hash|
            key = definitions[field.custom_field_definition_id].key
            hash[key] = field.value.to_s.strip if field.value.present?
          end
          # A value already in metadata wins: it was written after the migration.
          stored = payment.metadata.to_h.deep_stringify_keys.fetch(PayuMetafield::NAMESPACE, {})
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
