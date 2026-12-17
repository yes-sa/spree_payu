# frozen_string_literal: true

require 'spec_helper'

RSpec.describe PayuMetafield do
  let(:payment) { create(:payment, metadata: { 'gateway_processing_errors' => [{ 'message' => 'kept' }] }) }

  describe 'the set of fields' do
    it 'covers exactly the three payu keys' do
      expect(described_class::ALL.map(&:full_key)).to eq(%w[payu.token payu.payment_url payu.pay_method])
    end

    it 'cannot be extended at runtime' do
      expect { described_class.new('whatever', 'Whatever') }.to raise_error(NoMethodError)
    end

    it 'freezes its instances' do
      expect(described_class::ALL).to all(be_frozen)
    end
  end

  describe '#write_to / #read_from' do
    it 'keeps the value in metadata["payu"] and leaves other metadata alone' do
      described_class::PAY_METHOD.write_to(payment, 'BLIK')

      reloaded = Spree::Payment.find(payment.id)
      expect(described_class::PAY_METHOD.read_from(reloaded)).to eq('BLIK')
      expect(reloaded.metadata['payu']).to eq('pay_method' => 'BLIK')
      expect(reloaded.metadata['gateway_processing_errors']).to eq([{ 'message' => 'kept' }])
    end

    it 'adds to what is stored instead of replacing it' do
      described_class::TOKEN.write_to(payment, 'ORD1')
      described_class::PAY_METHOD.write_to(payment, 'Card')

      expect(Spree::Payment.find(payment.id).metadata['payu']).to eq('token' => 'ORD1', 'pay_method' => 'Card')
    end

    it 'skips blank values so a stored value is never wiped' do
      described_class::PAY_METHOD.write_to(payment, 'Card')
      described_class::PAY_METHOD.write_to(payment, nil)
      described_class::PAY_METHOD.write_to(payment, '')

      expect(described_class::PAY_METHOD.read_from(Spree::Payment.find(payment.id))).to eq('Card')
    end

    it 'returns nil for a field that was never written' do
      expect(described_class::PAYMENT_URL.read_from(payment)).to be_nil
    end

    it 'writes into an unsaved payment without saving it' do
      fresh = build(:payment)
      described_class::TOKEN.write_to(fresh, 'ORD2')

      expect(fresh).to be_new_record
      expect(described_class::TOKEN.read_from(fresh)).to eq('ORD2')
    end
  end
end
