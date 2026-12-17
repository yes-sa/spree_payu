# frozen_string_literal: true

module SpreePayu
  module PaymentDecorator
    def self.prepended(base)
      # A PayU payment added to a placed order (staff from the Admin API or
      # dashboard, a retry) gets its PayU order - and so its payment link - as
      # soon as it is saved, as on 5.x. After commit, so the HTTP call never
      # runs inside a DB transaction. Checkout payments belong to a cart and are
      # registered when the order is placed (Spree::Gateway::Payu#authorize).
      base.after_commit :register_at_payu, on: :create, if: :register_at_payu_on_create?

      # Payments holding a PayU order id, from response_code (Spree 6), the
      # PayU metadata, or the top-level `token` an older 5.x payment kept in
      # public_metadata (folded into metadata by Spree's migration).
      base.scope :by_payu_token, lambda { |token|
        payu_methods = Spree::PaymentMethod.unscoped.where(type: SpreePayu::PAYMENT_METHOD_CLASS_NAMES).select(:id)
        payu_payments = where(payment_method_id: payu_methods)
        payu_payments.where(response_code: token.to_s).
          or(payu_payments.where("#{table_name}.metadata -> 'payu' ->> 'token' = ?", token.to_s)).
          or(payu_payments.where("#{table_name}.metadata ->> 'token' = ?", token.to_s))
      }
    end

    module ClassMethods
      # The payment a PayU order id belongs to. Falls back to the 5.x custom field
      # (`payu.token`) for payments not yet moved by spree_payu:metadata:backfill.
      def find_by_payu_token(token)
        return if token.blank?

        by_payu_token(token).reorder(:id).first || legacy_payu_token_payment(token)
      end

      private

      def legacy_payu_token_payment(token)
        return unless defined?(Spree::CustomField)

        payu_methods = Spree::PaymentMethod.unscoped.where(type: SpreePayu::PAYMENT_METHOD_CLASS_NAMES).select(:id)
        payment = where(payment_method_id: payu_methods).with_custom_field_key_value(PayuMetafield::TOKEN.full_key, token.to_s).reorder(:id).first
        payment&.payu&.adopt_legacy_custom_fields!
        payment
      rescue ActiveRecord::StatementInvalid
        nil
      end
    end

    def payu
      @payu ||= PayuPayment.new(self)
    end

    def payu_payment?
      payment_method.is_a?(Spree::Gateway::Payu)
    end

    def reload(*)
      @payu = nil
      super
    end

    private

    def register_at_payu_on_create?
      !SpreePayu::DeferredRegistration.active? && payu_payment? && order_id.present? && order&.completed? &&
        !has_invalid_status?
    end

    def register_at_payu
      SpreePayu::RegisterPayment.call(payment: self)
    rescue StandardError => e
      SpreePayu.report(e, payment_id: id)
    end
  end
end

unless Spree::Payment.included_modules.include?(SpreePayu::PaymentDecorator)
  Spree::Payment.prepend(SpreePayu::PaymentDecorator)
  Spree::Payment.singleton_class.prepend(SpreePayu::PaymentDecorator::ClassMethods)
end
