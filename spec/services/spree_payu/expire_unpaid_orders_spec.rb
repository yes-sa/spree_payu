# frozen_string_literal: true

require 'spec_helper'

RSpec.describe SpreePayu::ExpireUnpaidOrders do
  let(:gateway) { create(:payu_payment_method) }
  let(:order) { create(:completed_order_with_totals, store: gateway.store, completed_at: 8.days.ago) }
  let!(:payment) { create_payu_payment(order: order, payment_method: gateway, token: 'ORD1') }

  before do
    allow_any_instance_of(Spree::Gateway::Payu).to receive(:available_for_order?).and_return(true)
    stub_payu_oauth
  end

  def expire
    described_class.call(ttl: 168.hours)
  end

  it 'cancels an old order PayU reports as canceled' do
    stub_payu_retrieve_order(order_id: 'ORD1', status: 'CANCELED')

    expect(expire).to include(checked: 1, canceled: 1)
    expect(order.reload).to be_canceled
  end

  it 'does not cancel when PayU cannot be reached' do
    stub_payu_retrieve_order(order_id: 'ORD1', status: 'CANCELED', http_status: 503)

    expect(expire).to include(in_flight: 1)
    expect(order.reload).not_to be_canceled
  end

  it 'syncs instead of canceling an order PayU reports as completed' do
    stub_payu_retrieve_order(order_id: 'ORD1', status: 'COMPLETED', total_amount: (order.total * 100).to_i.to_s)

    expire

    expect(order.reload).not_to be_canceled
    expect(order.payment_status).to eq('paid')
  end

  it 'ignores orders younger than the TTL' do
    order.update_columns(completed_at: 1.hour.ago)

    expect(expire[:checked]).to eq(0)
  end

  it 'runs as an Active Job' do
    stub_payu_retrieve_order(order_id: 'ORD1', status: 'CANCELED')

    SpreePayu::ExpireUnpaidOrdersJob.perform_now(168)

    expect(order.reload).to be_canceled
  end
end
