# frozen_string_literal: true

require 'spec_helper'

RSpec.describe SpreePayu::PaymentRedirect do
  let(:gateway) { create(:payu_payment_method) }
  let(:order) { create(:completed_order_with_totals, store: gateway.store) }

  before { allow_any_instance_of(Spree::Gateway::Payu).to receive(:available_for_order?).and_return(true) }

  it 'returns the page of a payment registered when the order was placed' do
    create_payu_payment(order: order, payment_method: gateway, token: 'ORD1')

    result = described_class.call(order: order)

    expect(result.success).to be(true)
    expect(result.redirect_url).to eq('https://merch-prod.snd.payu.com/pay/?orderId=ORD1&lang=en')
    expect(WebMock).not_to have_requested(:any, /payu\.com/)
  end

  it 'registers a payment PayU refused while the order was placed' do
    payment = SpreePayu::DeferredRegistration.during do
      create_payu_payment(order: order, payment_method: gateway, registered: false)
    end
    stub_payu_oauth
    stub_payu_create_order(order_id: 'ORD2', redirect_uri: 'https://pay.example/?orderId=ORD2')

    result = described_class.call(order: order)

    expect(result.redirect_url).to eq('https://pay.example/?orderId=ORD2&lang=en')
    expect(payment.reload.response_code).to eq('ORD2')
  end

  it 'fails when PayU still gives no page' do
    SpreePayu::DeferredRegistration.during { create_payu_payment(order: order, payment_method: gateway, registered: false) }
    stub_payu_oauth
    stub_payu_create_order_failure

    expect(described_class.call(order: order)).to have_attributes(success: false, error: :payment_redirect_missing)
  end

  it 'fails for an order with no PayU payment waiting' do
    expect(described_class.call(order: order)).to have_attributes(success: false, error: :no_awaiting_payment)
  end
end
