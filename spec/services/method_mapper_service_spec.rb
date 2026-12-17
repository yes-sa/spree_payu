# frozen_string_literal: true

require 'spec_helper'

RSpec.describe MethodMapperService do
  it 'names PayU pay method codes' do
    expect(described_class.name_for('blik', nil)).to eq('BLIK')
    expect(described_class.name_for('dpp', nil)).to eq('PayPo')
    expect(described_class.name_for('ai', nil)).to eq('PayU Raty')
    expect(described_class.name_for('c', nil)).to eq('Card')
  end

  it 'prefers the payment flow, which names the wallet behind a card payment' do
    expect(described_class.name_for('c', 'GOOGLE_PAY_TOKENIZED')).to eq('Google Pay')
    expect(described_class.name_for('c', 'APPLE_PAY')).to eq('Apple Pay')
  end

  it 'answers nil for an unknown code' do
    expect(described_class.name_for('zzz', nil)).to be_nil
  end
end
