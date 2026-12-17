# frozen_string_literal: true

require 'spec_helper'

RSpec.describe SpreePayu::FetchOrder do
  let(:gateway) { create(:payu_payment_method) }

  before { stub_payu_oauth }

  it 'returns PayU status, amount and currency of the order' do
    stub = stub_payu_retrieve_order(order_id: 'ORD1', status: 'COMPLETED', total_amount: '12345', currency: 'PLN')
           .with(headers: { 'Authorization' => 'Bearer access-token' })

    expect(described_class.call(gateway: gateway, payu_order_id: 'ORD1'))
      .to eq(status: 'COMPLETED', total_amount: '12345', currency_code: 'PLN')
    expect(stub).to have_been_requested
  end

  it 'returns nil when PayU answers an error' do
    stub_payu_retrieve_order(order_id: 'ORD1', status: 'COMPLETED', http_status: 500)

    expect(described_class.call(gateway: gateway, payu_order_id: 'ORD1')).to be_nil
  end

  it 'returns nil when PayU cannot be reached' do
    stub_request(:get, 'https://secure.snd.payu.com/api/v2_1/orders/ORD1').to_timeout

    expect(described_class.call(gateway: gateway, payu_order_id: 'ORD1')).to be_nil
  end

  it 'returns nil without an order id' do
    expect(described_class.call(gateway: gateway, payu_order_id: nil)).to be_nil
  end
end
