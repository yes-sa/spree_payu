# frozen_string_literal: true

require 'spec_helper'

RSpec.describe Spree::Gateway::Payu do
  subject(:gateway) { create(:payu_payment_method) }

  describe 'Spree 6 payment method contract' do
    it 'is a direct method: no payment session, no source, never charged by Spree' do
      expect(gateway.session_required?).to be(false)
      expect(gateway.source_required?).to be(false)
      expect(gateway.payment_profiles_supported?).to be(false)
      expect(gateway.resolved_capture_method).to eq('manual')
      expect(gateway.capture_at_checkout?).to be(false)
      expect(gateway.capture_on_dispatch?).to be(false)
    end

    it 'is registered with Spree with its installment and PayPo variants' do
      expect(Spree.payment_methods).to include(described_class, Spree::Gateway::PayuInstallment, Spree::Gateway::Paypo)
      expect(Spree::Gateway::PayuInstallment.superclass).to eq(described_class)
      expect(Spree::Gateway::Paypo.superclass).to eq(described_class)
    end

    it 'keeps the client secret and second key out of the plain preferences column' do
      gateway.reload

      expect(gateway.preferences.keys.map(&:to_s)).not_to include('payu_client_secret', 'payu_second_key')
      expect(gateway.secret_preferences.keys.map(&:to_s)).to include('payu_client_secret', 'payu_second_key')
      expect(gateway.preferred_payu_second_key).to eq('second-key')
    end

    it 'keeps the 5.x preference set' do
      expect(described_class.preference_definitions.keys).to include(
        :payu_client_id, :payu_pos_id, :payu_second_key, :payu_pay_methods_type, :payu_pay_methods_value,
        :payu_client_secret, :test_mode, :return_url, :return_status_url, :max_payment_amount, :min_payment_amount,
        :payment_method_type, :delivery_method_ids, :image_url
      )
    end
  end

  describe 'API hosts' do
    it 'uses the sandbox in test mode and production otherwise' do
      expect(gateway.order_url).to eq('https://secure.snd.payu.com/api/v2_1/orders')
      expect(gateway.authorize_url).to eq('https://secure.snd.payu.com/pl/standard/user/oauth/authorize')
      expect(gateway.verify_url('X')).to eq('https://secure.snd.payu.com/api/v2_1/orders/X/captures')
      expect(gateway.transactions_url('X')).to eq('https://secure.snd.payu.com/api/v2_1/orders/X/transactions')

      gateway.preferred_test_mode = false

      expect(gateway.order_url).to eq('https://secure.payu.com/api/v2_1/orders')
      expect(gateway.authorize_url).to eq('https://secure.payu.com/pl/standard/user/oauth/authorize')
    end
  end

  describe '#access_token / #authorize without arguments' do
    it 'asks PayU for a client_credentials token with a form body' do
      stub = stub_payu_oauth(token: 'tok-1').with(
        body: 'grant_type=client_credentials&client_id=300746&client_secret=client-secret',
        headers: { 'Content-Type' => 'application/x-www-form-urlencoded' }
      )

      expect(gateway.authorize).to eq('tok-1')
      expect(gateway.access_token).to eq('tok-1')
      expect(stub).to have_been_requested.twice
    end

    it 'answers nil when PayU refuses' do
      stub_request(:post, 'https://secure.snd.payu.com/pl/standard/user/oauth/authorize').to_return(status: 401, body: '{}')

      expect(gateway.access_token).to be_nil
    end
  end

  describe 'payload sent to PayU when an order is registered' do
    let(:cart) { payu_cart(payment_method: gateway) }
    let(:order) do
      cart.update_columns(last_ip_address: '10.0.0.1')
      add_payu_payment(cart, gateway)
      stub_payu_oauth
      stub_payu_create_order
      complete_cart(cart).value
    end
    let(:payment) { order.payments.last }

    def expected_payload(extra = {})
      bill = order.bill_address
      ship = order.ship_address
      item = order.line_items.first
      {
        customerIp: '10.0.0.1',
        merchantPosId: '300746',
        description: order.number,
        currencyCode: order.currency,
        totalAmount: '2000',
        products: [{ quantity: 1, unitPrice: '2000', name: item.name }],
        continueUrl: "https://shop.example.com/orders/#{order.number}",
        notifyUrl: "https://api.example.com/gateway/payu/comeback/#{gateway.id}/#{order.id}",
        extOrderId: "#{order.number}|#{payment.number}",
        buyer: {
          email: 'buyer@example.com',
          phone: bill.phone,
          firstName: bill.first_name,
          lastName: bill.last_name,
          language: 'en',
          delivery: { street: ship.address1, postalCode: ship.postal_code, city: ship.city, countryCode: 'US' }
        }
      }.merge(extra)
    end

    it 'is the 5.x payload, key for key and in the same order' do
      payload = gateway.register_order_payload(order, payment, gateway.id)

      expect(payload).to eq(expected_payload)
      expect(payload.keys).to eq(%i[customerIp merchantPosId description currencyCode totalAmount products continueUrl
                                    notifyUrl extOrderId buyer])
    end

    it 'adds payMethods for a method pinned to one PayU pay method (BLIK)' do
      gateway.update!(preferred_payu_pay_methods_type: 'PBL', preferred_payu_pay_methods_value: 'blik')

      payload = gateway.register_order_payload(order, payment, gateway.id)

      expect(payload).to eq(expected_payload(payMethods: { payMethod: { type: 'PBL', value: 'blik', amount: '2000' } }))
    end

    it 'takes the continue and notify base URLs from the host configuration when set' do
      SpreePayu.config.return_base_url = ->(_method) { 'https://www.verona.example' }
      SpreePayu.config.notify_base_url = ->(_method) { 'https://backend.verona.example' }

      payload = gateway.register_order_payload(order, payment, gateway.id)

      expect(payload[:continueUrl]).to eq("https://www.verona.example/orders/#{order.number}")
      expect(payload[:notifyUrl]).to eq("https://backend.verona.example/gateway/payu/comeback/#{gateway.id}/#{order.id}")
    ensure
      SpreePayu.config.return_base_url = nil
      SpreePayu.config.notify_base_url = nil
    end

    it 'posts it as JSON with the bearer token and keeps what PayU answered' do
      order
      expect(
        a_request(:post, 'https://secure.snd.payu.com/api/v2_1/orders').with(
          headers: { 'Authorization' => 'Bearer access-token', 'Content-Type' => 'application/json' },
          body: expected_payload.to_json
        )
      ).to have_been_made.once

      expect(payment.payu.token).to eq('PAYU-ORDER-1')
      expect(payment.payu.payment_url).to eq('https://merch-prod.snd.payu.com/pay/?orderId=PAYU-ORDER-1&token=abc&lang=en')
      expect(payment.response_code).to eq('PAYU-ORDER-1')
    end
  end

  describe '#register_order when PayU refuses' do
    let(:order) { create(:completed_order_with_totals, store: gateway.store) }
    let(:payment) { create_payu_payment(order: order, payment_method: gateway, registered: false) }

    before do
      allow(gateway).to receive(:available_for_order?).and_return(true)
      stub_payu_oauth
      stub_payu_create_order_failure
    end

    it 'stores nothing and answers nil' do
      expect(gateway.register_order(order, payment.id, gateway.id)).to be_nil
      expect(payment.reload.payu.token).to be_nil
      expect(payment.response_code).to be_nil
    end
  end

  describe 'gateway verbs (no PayU call, as on 5.x)' do
    it 'answers success for capture, void, purchase, cancel and credit' do
      expect(gateway.capture(1000, 'X', {})).to be_success
      expect(gateway.void('X', {})).to be_success
      expect(gateway.purchase(1000, nil, {})).to be_success
      expect(gateway.cancel('X', nil, refund: true)).to be_success
      expect(gateway.credit(1000, 'X', {})).to be_success
      expect(gateway.credit(1000, 'X', {}).message).to eq('Refund successful')
      expect(WebMock).not_to have_requested(:any, /payu\.com/)
    end

    it 'lets staff capture checkout/pending payments and void anything not void' do
      expect(gateway.can_capture?(build(:payment, status: 'pending'))).to be(true)
      expect(gateway.can_capture?(build(:payment, status: 'completed'))).to be(false)
      expect(gateway.can_void?(build(:payment, status: 'completed'))).to be(true)
      expect(gateway.can_void?(build(:payment, status: 'void'))).to be(false)
      expect(gateway.actions).to eq(%w[capture void])
    end
  end

  describe '#verify_transaction' do
    let(:order) { create(:completed_order_with_totals, store: gateway.store) }
    let(:payment) { create_payu_payment(order: order, payment_method: gateway, token: 'PAYU-1') }

    before { allow_any_instance_of(described_class).to receive(:available_for_order?).and_return(true) }

    it 'refuses blank values and unknown statuses' do
      expect(gateway.verify_transaction(nil, payment, '100', 'PLN', 'PAYU-1')).to be(false)
      expect(gateway.verify_transaction('COMPLETED', payment, nil, 'PLN', 'PAYU-1')).to be(false)
      expect(gateway.verify_transaction('REJECTED', payment, '100', 'PLN', 'PAYU-1')).to be(false)
      expect(payment.reload.status).to eq('pending')
    end

    it 'leaves a PENDING payment alone' do
      expect(gateway.verify_transaction('PENDING', payment, '100', 'PLN', 'PAYU-1')).to be(true)
      expect(payment.reload.status).to eq('pending')
    end

    it 'confirms WAITING_FOR_CONFIRMATION at PayU without completing the payment' do
      stub_payu_oauth
      capture = stub_payu_capture(order_id: 'PAYU-1').with(headers: { 'Authorization' => 'Bearer access-token' })

      expect(gateway.verify_transaction('WAITING_FOR_CONFIRMATION', payment, '1000', 'PLN', 'PAYU-1')).to be(true)
      expect(capture).to have_been_requested
      expect(payment.reload.status).to eq('pending')
    end

    it 'answers false when PayU refuses the confirmation' do
      stub_payu_oauth
      stub_payu_capture(order_id: 'PAYU-1', http_status: 500)

      expect(gateway.verify_transaction('WAITING_FOR_CONFIRMATION', payment, '1000', 'PLN', 'PAYU-1')).to be(false)
    end

    it 'completes the payment on COMPLETED with the amount PayU took and records it' do
      amount_in_hundredths = (order.total * 100).to_i.to_s

      expect(gateway.verify_transaction('COMPLETED', payment, amount_in_hundredths, 'PLN', 'PAYU-1')).to be(true)

      payment.reload
      expect(payment.status).to eq('completed')
      expect(payment.amount).to eq(order.total)
      expect(payment.capture_events.map { |event| [event.amount, event.status, event.transaction_id] })
        .to eq([[order.total, 'completed', 'PAYU-1']])
      expect(payment.metadata).to include('order_id' => 'PAYU-1', 'currency' => 'PLN', 'amount' => amount_in_hundredths)
    end

    it 'never completes a payment twice' do
      amount = (order.total * 100).to_i.to_s
      gateway.verify_transaction('COMPLETED', payment, amount, 'PLN', 'PAYU-1')
      gateway.verify_transaction('COMPLETED', payment.reload, amount, 'PLN', 'PAYU-1')

      expect(payment.reload.capture_events.count).to eq(1)
    end

    it 'voids the payment on CANCELED' do
      expect(gateway.verify_transaction('CANCELED', payment, '1000', 'PLN', 'PAYU-1')).to be(true)
      expect(payment.reload.status).to eq('void')
    end
  end

  describe '#fetch_transaction_pay_method' do
    before { stub_payu_oauth }

    it 'maps the pay method code' do
      stub_payu_transactions(order_id: 'PAYU-1', pay_method: 'blik')

      expect(gateway.fetch_transaction_pay_method('PAYU-1')).to eq('BLIK')
    end

    it 'prefers the payment flow for wallets' do
      stub_payu_transactions(order_id: 'PAYU-1', pay_method: 'c', payment_flow: 'APPLE_PAY')

      expect(gateway.fetch_transaction_pay_method('PAYU-1')).to eq('Apple Pay')
    end

    it 'answers nil when PayU refuses' do
      stub_request(:get, 'https://secure.snd.payu.com/api/v2_1/orders/PAYU-1/transactions').to_return(status: 500, body: '{}')

      expect(gateway.fetch_transaction_pay_method('PAYU-1')).to be_nil
    end
  end

  describe '#language' do
    it 'is the language part of the store locale' do
      expect(gateway.language(instance_double(Spree::Store, default_locale: 'pl-PL'))).to eq('pl')
      expect(gateway.language(instance_double(Spree::Store, default_locale: 'cs'))).to eq('cs')
    end
  end

  describe '#amount' do
    it 'is the amount in hundredths, as a string' do
      expect(gateway.amount(BigDecimal('199.99'))).to eq('19999')
      expect(gateway.amount(20)).to eq('2000')
    end
  end
end
