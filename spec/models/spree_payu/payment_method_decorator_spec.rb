# frozen_string_literal: true

require 'spec_helper'

RSpec.describe SpreePayu::PaymentMethodDecorator, :availability do
  let(:payment_method) { create(:payu_payment_method) }
  let(:cart) { payu_cart(payment_method: payment_method, total_price: 100) }
  let(:delivery_method_id) { cart.fulfillments.first.delivery_method.id }

  before { cart }

  it 'is available when every chosen delivery method is on its list' do
    payment_method.update!(preferred_delivery_method_ids: "999, #{delivery_method_id}")

    expect(payment_method.available_for_order?(cart)).to be(true)
    expect(cart.payment_methods).to include(payment_method)
  end

  it 'is not available for a delivery method missing from its list' do
    payment_method.update!(preferred_delivery_method_ids: '999')

    expect(payment_method.available_for_order?(cart)).to be(false)
    expect(cart.payment_methods).not_to include(payment_method)
  end

  it 'is not available without a list or with an empty one' do
    payment_method.update!(preferred_delivery_method_ids: nil)
    expect(payment_method.available_for_order?(cart)).to be(false)

    payment_method.update!(preferred_delivery_method_ids: '')
    expect(payment_method.available_for_order?(cart)).to be(false)
  end

  it 'is not available while no delivery method is chosen' do
    payment_method.update!(preferred_delivery_method_ids: delivery_method_id.to_s)

    expect(payment_method.available_for_shipment_method?([])).to be(false)
  end

  it 'respects min and max payment amounts (zero means no limit)' do
    payment_method.update!(preferred_delivery_method_ids: delivery_method_id.to_s)
    total = cart.reload.total

    payment_method.update!(preferred_min_payment_amount: total.to_i)
    expect(payment_method.available_for_order?(cart)).to be(false)

    payment_method.update!(preferred_min_payment_amount: 0, preferred_max_payment_amount: total.ceil.to_i)
    expect(payment_method.available_for_order?(cart)).to be(false)

    payment_method.update!(preferred_max_payment_amount: 0)
    expect(payment_method.available_for_order?(cart)).to be(true)
  end

  it 'refuses a PayU payment the cart cannot use' do
    payment_method.update!(preferred_delivery_method_ids: '999')

    payment = cart.payments.build(payment_method: payment_method, amount: cart.total)

    expect(payment).not_to be_valid
  end

  it 'shows the storefront its icon and checkout group' do
    payment_method.update!(preferred_payment_method_type: 'blik', preferred_image_url: 'https://cdn.example/blik.svg')

    expect(payment_method.public_preferences).to include(payment_method_type: 'blik',
                                                         image_url: 'https://cdn.example/blik.svg')
    expect(payment_method.public_preferences.keys).not_to include(:payu_client_secret, :payu_second_key)
  end
end
