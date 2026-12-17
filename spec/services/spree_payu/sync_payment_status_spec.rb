# frozen_string_literal: true

require 'spec_helper'

RSpec.describe SpreePayu::SyncPaymentStatus do
  let(:gateway) { create(:payu_payment_method) }
  let(:order) { create(:completed_order_with_totals, store: gateway.store) }
  let!(:payment) { create_payu_payment(order: order, payment_method: gateway, token: 'ORD1') }
  let(:amount) { (order.total * 100).to_i.to_s }

  before do
    allow_any_instance_of(Spree::Gateway::Payu).to receive(:available_for_order?).and_return(true)
    stub_payu_oauth
  end

  it 'completes the payment and marks the order paid when PayU reports COMPLETED' do
    stub_payu_retrieve_order(order_id: 'ORD1', status: 'COMPLETED', total_amount: amount)

    expect(described_class.call(order: order)).to be(true)
    expect(payment.reload.status).to eq('completed')
    expect(order.reload.payment_status).to eq('paid')
    expect(order.payment_total).to eq(order.total)
  end

  it 'leaves a payment PayU still waits for' do
    stub_payu_retrieve_order(order_id: 'ORD1', status: 'PENDING', total_amount: amount)

    expect(described_class.call(order: order)).to be(true)
    expect(payment.reload.status).to eq('pending')
  end

  it 'answers false when PayU cannot be reached' do
    stub_payu_retrieve_order(order_id: 'ORD1', status: 'COMPLETED', http_status: 503)

    expect(described_class.call(order: order)).to be(false)
    expect(payment.reload.status).to eq('pending')
  end

  it 'answers false for an order without an unpaid PayU payment' do
    payment.update_columns(status: 'completed')

    expect(described_class.call(order: order)).to be(false)
  end
end
