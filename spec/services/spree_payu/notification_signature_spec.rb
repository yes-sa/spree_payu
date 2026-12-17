# frozen_string_literal: true

require 'spec_helper'

RSpec.describe SpreePayu::NotificationSignature do
  let(:body) { '{"order":{"orderId":"ABC","status":"COMPLETED"}}' }
  let(:second_key) { 'second-key' }

  def check(header, raw_body: body, key: second_key)
    described_class.call(header: header, raw_body: raw_body, second_key: key)
  end

  it 'accepts a valid MD5 signature' do
    expect(check(payu_signature_header(body))).to have_attributes(valid?: true, reason: :ok, algorithm: 'MD5')
  end

  it 'accepts a valid SHA-256 signature' do
    expect(check(payu_signature_header(body, algorithm: 'SHA-256'))).to have_attributes(valid?: true, algorithm: 'SHA-256')
  end

  it 'rejects a signature computed over a different body' do
    forged = body.sub('COMPLETED', 'CANCELED')

    expect(check(payu_signature_header(body), raw_body: forged)).to have_attributes(valid?: false, reason: :mismatch)
  end

  it 'rejects a signature made with the wrong key' do
    expect(check(payu_signature_header(body, second_key: 'other'))).to have_attributes(valid?: false, reason: :mismatch)
  end

  it 'reports a missing header' do
    expect(check(nil)).to have_attributes(valid?: false, reason: :missing_header)
  end

  it 'reports a missing second key' do
    expect(check(payu_signature_header(body), key: '')).to have_attributes(valid?: false, reason: :missing_second_key)
  end

  it 'reports a missing signature' do
    expect(check('sender=checkout;algorithm=MD5')).to have_attributes(valid?: false, reason: :missing_signature)
  end

  it 'reports an unsupported algorithm' do
    expect(check('sender=checkout;signature=abc;algorithm=SHA-512')).to have_attributes(valid?: false, reason: :unsupported_algorithm)
  end
end
