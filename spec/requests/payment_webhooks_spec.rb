# frozen_string_literal: true

require 'spec_helper'

# Spree's generic endpoint, POST /api/v3/webhooks/payments/:payment_method_id.
RSpec.describe 'PayU through the Spree payment webhook endpoint', type: :request do
  let(:gateway) { create(:payu_payment_method) }
  let(:order) { create(:completed_order_with_totals, store: gateway.store) }
  let!(:payment) { create_payu_payment(order: order, payment_method: gateway, token: 'ORD1') }
  let(:amount) { (order.total * 100).to_i.to_s }
  let(:body) { payu_notification_body(order_id: 'ORD1', status: 'COMPLETED', total_amount: amount) }

  def deliver(signature)
    post "/api/v3/webhooks/payments/#{gateway.prefixed_id}", params: body,
                                                            headers: { 'CONTENT_TYPE' => 'application/json', 'OpenPayU-Signature' => signature }
  end

  it 'refuses a bad signature with 401' do
    deliver(payu_signature_header(body, second_key: 'wrong'))

    expect(response).to have_http_status(:unauthorized)
  end

  it 'acknowledges a signed notification and settles the payment in a job' do
    stub_payu_oauth
    stub_payu_transactions(order_id: 'ORD1')
    stub_payu_retrieve_order(order_id: 'ORD1', status: 'COMPLETED', total_amount: amount)

    perform_enqueued_jobs(only: SpreePayu::ProcessNotificationJob) { deliver(payu_signature_header(body)) }

    expect(response).to have_http_status(:ok)
    expect(payment.reload.status).to eq('completed')
  end
end
