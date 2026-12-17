# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'PayU checkout: order placed first, paid afterwards' do
  let!(:payment_method) { create(:payu_payment_method) }
  let(:cart) { payu_cart(payment_method: payment_method) }

  before do
    stub_payu_oauth
    stub_payu_create_order
  end

  it 'places the order with a pending, registered PayU payment' do
    add_payu_payment(cart, payment_method)

    result = complete_cart(cart)

    expect(result).to be_success
    order = result.value
    expect(order).to be_completed
    payment = order.payments.last
    expect(payment.status).to eq('pending')
    expect(payment.payu.token).to eq('PAYU-ORDER-1')
    expect(payment.response_code).to eq('PAYU-ORDER-1')
    expect(payment.payu.payment_url).to eq('https://merch-prod.snd.payu.com/pay/?orderId=PAYU-ORDER-1&token=abc&lang=en')
    expect(order.reload.payment_status).not_to eq('paid')
  end
end
