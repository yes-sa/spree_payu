# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'PayU notifications (notifyUrl)', type: :request do
  let(:gateway) { create(:payu_payment_method) }
  let(:order) { create(:completed_order_with_totals, store: gateway.store) }
  let!(:payment) { create_payu_payment(order: order, payment_method: gateway, token: 'ORD1') }
  let(:amount) { (order.total * 100).to_i.to_s }
  let(:body) { payu_notification_body(order_id: 'ORD1', status: 'COMPLETED', total_amount: amount) }
  let(:path) { "/gateway/payu/comeback/#{gateway.id}/#{order.id}" }

  def notify(raw_body = body, signature: payu_signature_header(raw_body), to: path)
    headers = { 'CONTENT_TYPE' => 'application/json' }
    headers['OpenPayU-Signature'] = signature if signature
    post to, params: raw_body, headers: headers
  end

  before do
    stub_payu_oauth
    stub_payu_transactions(order_id: 'ORD1', pay_method: 'blik')
  end

  it 'completes a payment still awaiting PayU and marks the order paid' do
    stub_payu_retrieve_order(order_id: 'ORD1', status: 'COMPLETED', total_amount: amount)

    notify

    expect(response).to have_http_status(:ok)
    expect(payment.reload.status).to eq('completed')
    expect(payment.payu.pay_method).to eq('BLIK')
    expect(order.reload.payment_status).to eq('paid')
  end

  it 'answers on the 5.x paths of the installment and PayPo methods too' do
    stub_payu_retrieve_order(order_id: 'ORD1', status: 'PENDING', total_amount: amount)

    %W[/gateway/payu_installment/comeback/#{gateway.id}/#{order.id} /gateway/paypo/comeback/#{gateway.id}/#{order.id}].each do |other|
      notify(to: other)
      expect(response).to have_http_status(:ok)
    end
  end

  it 'voids the payment when PayU canceled the order' do
    stub_payu_retrieve_order(order_id: 'ORD1', status: 'CANCELED', total_amount: amount)

    notify(payu_notification_body(order_id: 'ORD1', status: 'CANCELED', total_amount: amount))

    expect(response).to have_http_status(:ok)
    expect(payment.reload.status).to eq('void')
  end

  it 'confirms WAITING_FOR_CONFIRMATION at PayU' do
    stub_payu_retrieve_order(order_id: 'ORD1', status: 'WAITING_FOR_CONFIRMATION', total_amount: amount)
    capture = stub_payu_capture(order_id: 'ORD1')

    notify(payu_notification_body(order_id: 'ORD1', status: 'WAITING_FOR_CONFIRMATION', total_amount: amount))

    expect(response).to have_http_status(:ok)
    expect(capture).to have_been_requested
    expect(payment.reload.status).to eq('pending')
  end

  describe 'untrusted notification body' do
    it 'acts on the status, amount and currency fetched from PayU, not on the request body' do
      stub_payu_retrieve_order(order_id: 'ORD1', status: 'PENDING', total_amount: amount)

      notify # the body says COMPLETED

      expect(response).to have_http_status(:ok)
      expect(payment.reload.status).to eq('pending')
    end

    it 'completes the payment with the amount PayU reports, not the forged one' do
      stub_payu_retrieve_order(order_id: 'ORD1', status: 'COMPLETED', total_amount: amount)

      notify(payu_notification_body(order_id: 'ORD1', status: 'COMPLETED', total_amount: '1'))

      expect(payment.reload.amount).to eq(order.total)
    end

    it 'answers 503 and leaves the payment untouched when PayU cannot be reached' do
      stub_payu_retrieve_order(order_id: 'ORD1', status: 'COMPLETED', http_status: 500)

      notify

      expect(response).to have_http_status(:service_unavailable)
      expect(payment.reload.status).to eq('pending')
    end

    it 'rejects a notification without a signature and leaves the payment untouched' do
      notify(signature: nil)

      expect(response).to have_http_status(:unauthorized)
      expect(payment.reload.status).to eq('pending')
    end

    it 'rejects a notification signed over a different body (forged amount)' do
      notify(payu_notification_body(order_id: 'ORD1', total_amount: '1'), signature: payu_signature_header(body))

      expect(response).to have_http_status(:unauthorized)
    end

    it 'rejects a notification signed with the wrong key' do
      notify(signature: payu_signature_header(body, second_key: 'wrong'))

      expect(response).to have_http_status(:unauthorized)
    end

    it 'fails closed when the gateway has no second key' do
      gateway.update!(preferred_payu_second_key: '')

      notify(signature: payu_signature_header(body, second_key: ''))

      expect(response).to have_http_status(:unauthorized)
    end

    it 'accepts a SHA-256 signature' do
      stub_payu_retrieve_order(order_id: 'ORD1', status: 'PENDING', total_amount: amount)

      notify(signature: payu_signature_header(body, algorithm: 'SHA-256'))

      expect(response).to have_http_status(:ok)
    end

    it 'acknowledges a duplicate for an already completed payment without touching it' do
      payment.update_columns(status: 'completed')

      notify

      expect(response).to have_http_status(:ok)
      expect(WebMock).not_to have_requested(:get, %r{/api/v2_1/orders/ORD1$})
    end
  end

  it 'answers 422 for an unknown PayU order' do
    notify(payu_notification_body(order_id: 'UNKNOWN'))

    expect(response).to have_http_status(:unprocessable_content)
  end

  it 'answers 422 without an order id' do
    notify('{}')

    expect(response).to have_http_status(:unprocessable_content)
  end

  it 'finds a payment registered by 5.x through its payu.token custom field' do
    payment.update_columns(response_code: nil, metadata: {})
    Spree.custom_fields.enabled_resources << Spree::Payment unless Spree.custom_fields.enabled_resources.include?(Spree::Payment)
    payment.set_custom_field('payu.token', 'ORD1')
    stub_payu_retrieve_order(order_id: 'ORD1', status: 'PENDING', total_amount: amount)

    notify

    expect(response).to have_http_status(:ok)
  end
end
