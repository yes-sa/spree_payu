# frozen_string_literal: true

require 'spec_helper'

RSpec.describe SpreePayu::RegisterPayment do
  let(:gateway) { create(:payu_payment_method) }
  let(:order) { create(:completed_order_with_totals, store: gateway.store) }
  let(:payment) do
    SpreePayu::DeferredRegistration.during { create_payu_payment(order: order, payment_method: gateway, registered: false) }
  end

  before do
    allow_any_instance_of(Spree::Gateway::Payu).to receive(:available_for_order?).and_return(true)
    stub_payu_oauth
  end

  it 'registers the payment at PayU and returns its page' do
    stub_payu_create_order(order_id: 'ORD9', redirect_uri: 'https://pay.example/?orderId=ORD9')

    expect(described_class.call(payment: payment)).to eq('https://pay.example/?orderId=ORD9&lang=en')
    expect(payment.reload.payu.token).to eq('ORD9')
  end

  it 'never registers the same payment twice' do
    create_order = stub_payu_create_order

    first = described_class.call(payment: payment)
    second = described_class.call(payment: payment)

    expect(second).to eq(first)
    expect(create_order).to have_been_requested.once
  end

  it 'returns nil when PayU refuses' do
    stub_payu_create_order_failure

    expect(described_class.call(payment: payment)).to be_nil
  end
end
