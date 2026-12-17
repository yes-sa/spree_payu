# frozen_string_literal: true

# Builds a cart that is ready to complete with a PayU payment, the way the
# storefront gets there through the Store API.
module PayuCheckout
  def payu_cart(payment_method:, total_price: 20)
    cart = create(:cart_ready_for_delivery, line_items_price: BigDecimal(total_price), shipping_cost: 0,
                                            email: 'buyer@example.com')
    allow_all_delivery_methods!(payment_method, cart)
    cart
  end

  def allow_all_delivery_methods!(payment_method, purchase)
    ids = purchase.fulfillments.filter_map { |fulfillment| fulfillment.delivery_method&.id }
    ids = Spree::DeliveryMethod.pluck(:id) if ids.empty?
    payment_method.update!(preferred_delivery_method_ids: ids.join(','))
  end

  def add_payu_payment(cart, payment_method)
    cart.payments.create!(payment_method: payment_method, amount: cart.reload.total)
  end

  # A PayU payment on a placed order, already registered at PayU (so saving it
  # makes no PayU call).
  def create_payu_payment(order:, payment_method:, token: 'PAYU-1', status: 'pending', amount: nil, registered: true)
    metadata = registered ? { 'payu' => { 'token' => token, 'payment_url' => "https://merch-prod.snd.payu.com/pay/?orderId=#{token}&lang=en" } } : {}
    create(:payment, order: order, payment_method: payment_method, amount: amount || order.total, status: status,
                     response_code: registered ? token : nil, metadata: metadata)
  end

  def complete_cart(cart)
    Spree.carts_complete_workflow.call(cart: cart.reload)
  end
end

RSpec.configure do |config|
  config.include PayuCheckout
end
