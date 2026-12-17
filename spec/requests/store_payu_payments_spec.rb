# frozen_string_literal: true

require 'spec_helper'

RSpec.describe 'Store API: PayU payment of a placed order', type: :request do
  include_context 'API v3 Store'

  let!(:payment_method) { create(:payu_payment_method) }
  let(:cart) { payu_cart(payment_method: payment_method) }
  let(:headers) { api_key_headers.merge('x-spree-token' => order.token) }
  let(:base_path) { "/api/v3/store/orders/#{order.prefixed_id}/payu_payment" }
  let(:json) { JSON.parse(response.body) }

  before do
    stub_payu_oauth
    stub_payu_create_order
  end

  def place_order
    add_payu_payment(cart, payment_method)
    complete_cart(cart).value
  end

  describe 'choosing PayU on the cart' do
    let(:order) { nil }
    let(:cart_headers) { api_key_headers.merge('x-spree-token' => cart.token) }

    it 'accepts PayU as a payment that needs no session' do
      post "/api/v3/store/carts/#{cart.prefixed_id}/payments",
           params: { payment_method_id: payment_method.prefixed_id }, headers: cart_headers, as: :json

      expect(response).to have_http_status(:created)
      expect(cart.reload.payments.last.payment_method).to eq(payment_method)
    end

    it 'refuses PayU when the delivery method does not allow it', :availability do
      cart
      payment_method.update!(preferred_delivery_method_ids: '0')

      post "/api/v3/store/carts/#{cart.prefixed_id}/payments",
           params: { payment_method_id: payment_method.prefixed_id }, headers: cart_headers, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json.dig('error', 'code')).to eq('payment_method_unavailable')
    end
  end

  context 'with a placed order' do
    let!(:order) { place_order }

    describe 'GET' do
      it 'shows the PayU payment to the guest holding the order token' do
        get base_path, headers: headers

        expect(response).to have_http_status(:ok)
        expect(json['order_number']).to eq(order.number)
        expect(json['awaiting_payment']).to be(true)
        expect(json.dig('payment', 'payu_order_id')).to eq('PAYU-ORDER-1')
        expect(json.dig('payment', 'redirect_url')).to eq('https://merch-prod.snd.payu.com/pay/?orderId=PAYU-ORDER-1&token=abc&lang=en')
      end

      it 'finds the order by the id of the cart it was placed from' do
        get "/api/v3/store/orders/#{cart.prefixed_id}/payu_payment", headers: headers

        expect(response).to have_http_status(:ok)
        expect(json['order_id']).to eq(order.prefixed_id)
      end

      it 'does not show an order to someone without its token' do
        get base_path, headers: api_key_headers.merge('x-spree-token' => 'not-the-token')

        expect(response).to have_http_status(:not_found)
      end
    end

    describe 'POST (redirect after placing the order)' do
      it 'returns the PayU page to send the buyer to' do
        post base_path, headers: headers, as: :json

        expect(response).to have_http_status(:ok)
        expect(json['redirect_url']).to eq('https://merch-prod.snd.payu.com/pay/?orderId=PAYU-ORDER-1&token=abc&lang=en')
      end

      it 'registers at PayU now when PayU was down while placing the order' do
        payment = order.payments.last
        payment.update_columns(metadata: {}, response_code: nil)
        stub_payu_create_order(order_id: 'PAYU-LATER', redirect_uri: 'https://merch-prod.snd.payu.com/pay/?orderId=PAYU-LATER')

        post base_path, headers: headers, as: :json

        expect(response).to have_http_status(:ok)
        expect(json['redirect_url']).to eq('https://merch-prod.snd.payu.com/pay/?orderId=PAYU-LATER&lang=en')
        expect(payment.reload.payu.token).to eq('PAYU-LATER')
      end
    end

    describe 'POST /sync (buyer back from PayU)' do
      it 'marks the order paid when PayU reports the payment completed' do
        stub_payu_retrieve_order(order_id: 'PAYU-ORDER-1', status: 'COMPLETED', total_amount: (order.total * 100).to_i.to_s,
                                 currency: order.currency)
        stub_payu_transactions(order_id: 'PAYU-ORDER-1')

        post "#{base_path}/sync", headers: headers, as: :json

        expect(response).to have_http_status(:ok)
        expect(json['payment_status']).to eq('paid')
        expect(json['awaiting_payment']).to be(false)
        expect(json.dig('payment', 'status')).to eq('completed')
      end
    end

    describe 'POST /retry (pay again)' do
      it 'starts a new PayU payment after the first was canceled' do
        stub_payu_retrieve_order(order_id: 'PAYU-ORDER-1', status: 'CANCELED', total_amount: (order.total * 100).to_i.to_s,
                                 currency: order.currency)
        stub_payu_transactions(order_id: 'PAYU-ORDER-1')
        post "#{base_path}/sync", headers: headers, as: :json
        stub_payu_create_order(order_id: 'PAYU-RETRY', redirect_uri: 'https://merch-prod.snd.payu.com/pay/?orderId=PAYU-RETRY')

        post "#{base_path}/retry", headers: headers, as: :json

        expect(response).to have_http_status(:ok)
        expect(json['redirect_url']).to eq('https://merch-prod.snd.payu.com/pay/?orderId=PAYU-RETRY&lang=en')
        expect(order.reload.payments.map(&:status)).to contain_exactly('void', 'pending')
      end

      it 'refuses when the order is already paid' do
        order.payments.last.update_columns(status: 'completed')
        SpreePayu::OrderRefresh.call(order.reload)

        post "#{base_path}/retry", headers: headers, as: :json

        expect(response).to have_http_status(:unprocessable_content)
        expect(json.dig('error', 'code')).to start_with('payu_')
      end
    end
  end
end
