# frozen_string_literal: true

module SpreePayu
  # Settings every payment method carries in the shop (PayU and the others,
  # cash on delivery included), and the checkout availability rules built on
  # them. Semantics are those the shop runs today (Verona's decorator over the
  # 5.x gem):
  #
  # - delivery_method_ids: comma separated ids of the delivery methods the
  #   payment method may be used with, matched as a set. Every selected delivery
  #   method must be listed; a method with no list, or a purchase with no
  #   delivery method chosen yet, is not available.
  # - min/max_payment_amount (PayU methods): not available when the total is at
  #   or below the minimum, or at or above the maximum. Zero means no limit.
  module PaymentMethodDecorator
    def self.prepended(base)
      base.preference :payment_method_type, :string
      base.preference :delivery_method_ids, :string
      base.preference :image_url, :string
    end

    # The storefront picks the icon and the checkout group from these, so the
    # Store API shows them (payment method `public_preferences`).
    def public_preference_keys
      (super + %i[payment_method_type image_url]).uniq
    end

    def available_for_order?(order)
      return false unless super
      return false if below_min_payment_amount?(order)
      return false if above_max_payment_amount?(order)

      available_for_shipment_method?(delivery_records(order))
    end

    # @param shipments [Enumerable<Spree::Fulfillment>] the purchase's fulfillments
    def available_for_shipment_method?(shipments)
      preferred = preferred_delivery_method_ids
      return false if preferred.nil?

      selected_ids = Array(shipments).filter_map { |shipment| delivery_method_of(shipment)&.id&.to_s }
      return false if selected_ids.empty?

      allowed_ids = preferred.to_s.split(',').map(&:strip).compact_blank
      selected_ids.all? { |id| allowed_ids.include?(id) }
    end

    def below_min_payment_amount?(order)
      return false unless respond_to?(:preferred_min_payment_amount)

      min_amount = preferred_min_payment_amount.to_i
      return false if min_amount <= 0

      order.total <= min_amount
    end

    def above_max_payment_amount?(order)
      return false unless respond_to?(:preferred_max_payment_amount)

      max_amount = preferred_max_payment_amount.to_i
      return false if max_amount <= 0

      order.total >= max_amount
    end

    private

    def delivery_records(order)
      return order.fulfillments if order.respond_to?(:fulfillments)

      order.try(:shipments) || []
    end

    def delivery_method_of(fulfillment)
      return fulfillment.delivery_method if fulfillment.respond_to?(:delivery_method)

      fulfillment.try(:shipping_method)
    end
  end
end

unless Spree::PaymentMethod.included_modules.include?(SpreePayu::PaymentMethodDecorator)
  Spree::PaymentMethod.prepend(SpreePayu::PaymentMethodDecorator)
end
