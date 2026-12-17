# frozen_string_literal: true

require 'spec_helper'

RSpec.describe SpreePayu::RetryPayment do
  let(:gateway) { create(:payu_payment_method) }
  let(:order) { create(:completed_order_with_totals, store: gateway.store) }

  before do
    allow_any_instance_of(Spree::Gateway::Payu).to receive(:available_for_order?).and_return(true)
    stub_payu_oauth
  end

  context 'when the PayU payment was canceled' do
    let!(:old_payment) { create_payu_payment(order: order, payment_method: gateway, token: 'OLD', status: 'void') }

    it 'creates a new pending PayU payment for what is owed and returns its page' do
      stub_payu_create_order(order_id: 'NEW', redirect_uri: 'https://pay.example/?orderId=NEW')

      expect(described_class.available?(order: order)).to be(true)
      result = described_class.call(order: order)

      expect(result.success).to be(true)
      expect(result.redirect_url).to eq('https://pay.example/?orderId=NEW&lang=en')
      new_payment = order.payments.reorder(:id).last
      expect(new_payment).not_to eq(old_payment)
      expect(new_payment.status).to eq('pending')
      expect(new_payment.amount).to eq(order.total)
      expect(new_payment.response_code).to eq('NEW')
    end

    it 'removes the new payment when PayU gives no page, leaving the order as it was' do
      stub_payu_create_order_failure

      expect { described_class.call(order: order) }.not_to(change { order.payments.count })
      expect(described_class.call(order: order)).to have_attributes(success: false, error: :error)
      expect(old_payment.reload.status).to eq('void')
    end
  end

  context 'when the order already has a pending PayU payment with a page' do
    let!(:pending_payment) { create_payu_payment(order: order, payment_method: gateway, token: 'ORD1') }

    it 'returns that page after syncing it with PayU, without a new payment' do
      stub_payu_retrieve_order(order_id: 'ORD1', status: 'PENDING')

      result = described_class.call(order: order)

      expect(result.redirect_url).to eq(pending_payment.payu.payment_url)
      expect(order.payments.count).to eq(1)
    end

    it 'fails when the sync finds the order paid' do
      stub_payu_retrieve_order(order_id: 'ORD1', status: 'COMPLETED', total_amount: (order.total * 100).to_i.to_s)

      expect(described_class.call(order: order)).to have_attributes(success: false, error: :unavailable)
      expect(order.reload.payment_status).to eq('paid')
    end
  end

  context 'when the order is paid' do
    before do
      create_payu_payment(order: order, payment_method: gateway, token: 'ORD1', status: 'completed')
      order.refresh_payment_total!
      order.update_statuses!
    end

    it 'is not available' do
      expect(described_class.available?(order: order)).to be(false)
      expect(described_class.call(order: order)).to have_attributes(success: false, error: :unavailable)
    end
  end

  context 'when the order was not paid with PayU' do
    before { create(:check_payment, order: order, amount: order.total, status: 'void') }

    it 'is not available' do
      expect(described_class.available?(order: order)).to be(false)
    end
  end
end
