# frozen_string_literal: true

require 'spec_helper'

RSpec.describe PayuPayment do
  subject(:payu) { described_class.new(payment) }

  let(:payu_method) { create(:payu_payment_method) }
  let(:payment_status) { 'checkout' }
  let(:payment) { create(:payment, payment_method: payu_method, status: payment_status, response_code: nil) }
  # The very instance PayuPayment reaches through the payment.
  let(:gateway) { payment.payment_method }

  def store(values)
    PayuMetafield.write(payment, values)
    payment.reload
  end

  describe 'reading' do
    it 'exposes the payu data under domain names' do
      store('token' => 'ORD1', 'payment_url' => 'https://payu.test/pay?x=1&lang=pl', 'pay_method' => 'BLIK')

      expect(payu.token).to eq('ORD1')
      expect(payu.payment_url).to eq('https://payu.test/pay?x=1&lang=pl')
      expect(payu.pay_method).to eq('BLIK')
      expect(payu).to be_registered
    end

    it 'returns nil for data that was never written' do
      expect(payu.payment_url).to be_nil
      expect(payu).not_to be_registered
    end
  end

  describe '#register' do
    it 'stores what PayU returned and makes the PayU order id the response code' do
      payu.register(token: 'ORD1', payment_url: 'https://payu.test/pay?lang=pl')

      reloaded = Spree::Payment.find(payment.id)
      expect(reloaded.metadata['payu']).to eq('token' => 'ORD1', 'payment_url' => 'https://payu.test/pay?lang=pl')
      expect(reloaded.response_code).to eq('ORD1')
    end
  end

  describe '#record_settlement' do
    it 'keeps PayU order id, currency and amount at the top of the metadata, as 5.x private_metadata did' do
      store('token' => 'ORD1')

      payu.record_settlement(order_id: 'ORD1', currency: 'PLN', amount: '2000')

      expect(Spree::Payment.find(payment.id).metadata).to include(
        'order_id' => 'ORD1', 'currency' => 'PLN', 'amount' => '2000', 'payu' => { 'token' => 'ORD1' }
      )
    end
  end

  describe '#refresh_pay_method' do
    it 'never asks PayU for a payment PayU does not know (no token)' do
      allow(gateway).to receive(:fetch_transaction_pay_method)

      payu.refresh_pay_method('COMPLETED')

      expect(gateway).not_to have_received(:fetch_transaction_pay_method)
    end

    context 'when nothing but the token is stored yet' do
      before { store('token' => 'ORD1') }

      it 'fetches and stores the pay method, whatever the status' do
        allow(gateway).to receive(:fetch_transaction_pay_method).and_return('Klarna')

        payu.refresh_pay_method('WAITING_FOR_CONFIRMATION')

        expect(described_class.new(payment.reload).pay_method).to eq('Klarna')
      end

      it 'stores nothing when PayU does not know the method yet, and retries later' do
        allow(gateway).to receive(:fetch_transaction_pay_method).and_return(nil, 'BLIK')

        payu.refresh_pay_method('PENDING')
        expect(payu.pay_method).to be_nil

        payu.refresh_pay_method('PENDING')
        expect(payu.pay_method).to eq('BLIK')
        expect(described_class.new(Spree::Payment.find(payment.id)).pay_method).to eq('BLIK')
      end

      it 'asks PayU using the token it already holds' do
        allow(gateway).to receive(:fetch_transaction_pay_method).and_return('BLIK')

        payu.refresh_pay_method('PENDING')

        expect(gateway).to have_received(:fetch_transaction_pay_method).with('ORD1')
      end
    end

    context 'when a pay method is already stored' do
      before do
        store('token' => 'ORD1', 'pay_method' => 'Card')
        allow(gateway).to receive(:fetch_transaction_pay_method)
      end

      it 'leaves it alone on a non terminal status, without calling PayU' do
        payu.refresh_pay_method('PENDING')

        expect(payu.pay_method).to eq('Card')
        expect(gateway).not_to have_received(:fetch_transaction_pay_method)
      end

      it 'refreshes it on the terminal notification it actually processes' do
        allow(gateway).to receive(:fetch_transaction_pay_method).and_return('Apple Pay')

        payu.refresh_pay_method('COMPLETED')

        expect(described_class.new(payment.reload).pay_method).to eq('Apple Pay')
      end

      it 'refreshes it on CANCELED too' do
        allow(gateway).to receive(:fetch_transaction_pay_method).and_return('Google Pay')

        payu.refresh_pay_method('CANCELED')

        expect(described_class.new(payment.reload).pay_method).to eq('Google Pay')
      end

      context 'when the payment has already left checkout' do
        let(:payment_status) { 'completed' }

        it 'ignores a duplicate terminal notification, without calling PayU' do
          payu.refresh_pay_method('COMPLETED')

          expect(payu.pay_method).to eq('Card')
          expect(gateway).not_to have_received(:fetch_transaction_pay_method)
        end
      end
    end

    context 'when storing blows up' do
      it 'reports instead of stopping the transaction from being verified' do
        store('token' => 'ORD1')
        allow(gateway).to receive(:fetch_transaction_pay_method).and_return('BLIK')
        allow(PayuMetafield).to receive(:write).and_raise(StandardError, 'metadata invalid')
        allow(SpreePayu).to receive(:report)

        expect { payu.refresh_pay_method('COMPLETED') }.not_to raise_error
        expect(SpreePayu).to have_received(:report).once
      end
    end
  end
end
