# frozen_string_literal: true

require 'spec_helper'
require 'rake'

RSpec.describe SpreePayu::PaymentDecorator do
  let!(:payment_method) { create(:payu_payment_method) }
  let(:order) { create(:completed_order_with_totals) }

  # A 5.x payment: the PayU data sits in custom fields `payu.*` (the 5.x
  # metafields, renamed by Spree's migration), not in metadata.
  def legacy_payment(token:, payment_url: 'https://legacy.example/pay', pay_method: 'blik')
    payment = SpreePayu::DeferredRegistration.during do
      create(:payment, order: order, payment_method: payment_method, amount: order.total, status: 'pending',
                       response_code: nil, metadata: {})
    end
    { 'token' => token, 'payment_url' => payment_url, 'pay_method' => pay_method }.each do |key, value|
      definition = Spree::CustomFieldDefinition.find_by(resource_type: 'Spree::Payment', namespace: 'payu', key: key) ||
                   create(:custom_field_definition, resource_type: 'Spree::Payment', namespace: 'payu', key: key,
                                                    storefront_visible: false)
      create(:custom_field, resource: payment, custom_field_definition: definition, value: value)
    end
    payment
  end

  # An older 5.x payment: the PayU data at the top level of public_metadata,
  # folded into metadata by Spree's ConsolidateMetadataColumns migration.
  def public_metadata_payment(token:)
    SpreePayu::DeferredRegistration.during do
      create(:payment, order: order, payment_method: payment_method, amount: order.total, status: 'pending',
                       response_code: nil,
                       metadata: { 'token' => token, 'payment_url' => 'https://older.example/pay', 'order_id' => token })
    end
  end

  describe '.find_by_payu_token' do
    it 'finds by response_code and by the PayU metadata' do
      by_code = create_payu_payment(order: order, payment_method: payment_method, token: 'A1')
      by_metadata = create_payu_payment(order: order, payment_method: payment_method, token: 'B2')
      by_metadata.update_columns(response_code: 'other')

      expect(Spree::Payment.find_by_payu_token('A1')).to eq(by_code)
      expect(Spree::Payment.find_by_payu_token('B2')).to eq(by_metadata)
      expect(Spree::Payment.find_by_payu_token('')).to be_nil
    end

    it 'ignores payments of other payment methods' do
      create(:payment, order: order, response_code: 'A1')

      expect(Spree::Payment.find_by_payu_token('A1')).to be_nil
    end

    it 'finds a 5.x payment by its legacy custom field and moves the data into metadata' do
      payment = legacy_payment(token: 'LEGACY-1')

      found = Spree::Payment.find_by_payu_token('LEGACY-1')

      expect(found).to eq(payment)
      payment.reload
      expect(payment.response_code).to eq('LEGACY-1')
      expect(payment.metadata['payu']).to eq('token' => 'LEGACY-1', 'payment_url' => 'https://legacy.example/pay',
                                             'pay_method' => 'blik')
    end
  end

  describe 'payment from before the 5.x metafields' do
    it 'is found by its token and reads its PayU data' do
      payment = public_metadata_payment(token: 'OLDER-1')

      found = Spree::Payment.find_by_payu_token('OLDER-1')

      expect(found).to eq(payment)
      expect(found.payu.token).to eq('OLDER-1')
      expect(found.payu.payment_url).to eq('https://older.example/pay')
      expect(found.payu.pay_method).to be_nil
    end
  end

  describe 'PayU payment added to a placed order' do
    before do
      stub_payu_oauth
      stub_payu_create_order(order_id: 'STAFF-1', redirect_uri: 'https://merch-prod.snd.payu.com/pay/?orderId=STAFF-1')
    end

    it 'registers at PayU once saved, giving the payment its link' do
      payment = create(:payment, order: order, payment_method: payment_method, amount: order.total,
                                 status: 'checkout', response_code: nil, metadata: {})

      expect(payment.reload.payu.token).to eq('STAFF-1')
      expect(payment.payu.payment_url).to start_with('https://merch-prod.snd.payu.com/pay/?orderId=STAFF-1')
    end

    it 'does not register while registration is deferred' do
      payment = SpreePayu::DeferredRegistration.during do
        create(:payment, order: order, payment_method: payment_method, amount: order.total, status: 'checkout',
                         response_code: nil, metadata: {})
      end

      expect(payment.reload.payu).not_to be_registered
    end

    it 'never registers a payment of another method' do
      create(:payment, order: order, amount: order.total)

      expect(a_request(:post, %r{/api/v2_1/orders})).not_to have_been_made
    end
  end

  describe 'rake spree_payu:metadata:backfill' do
    before(:all) do
      Rails.application.load_tasks unless Rake::Task.task_defined?('spree_payu:metadata:backfill')
    end

    let(:task) { Rake::Task['spree_payu:metadata:backfill'] }

    after { task.reenable }

    it 'copies 5.x custom fields into metadata and response_code, printing counts only' do
      payment = legacy_payment(token: 'LEGACY-2')

      expect { task.invoke }.to output(/copied 1, already present 0, response codes set 1, skipped 0, failed 0/).to_stdout

      payment.reload
      expect(payment.response_code).to eq('LEGACY-2')
      expect(payment.metadata.dig('payu', 'payment_url')).to eq('https://legacy.example/pay')
    end

    it 'moves the top-level keys of an older payment under metadata["payu"]' do
      payment = public_metadata_payment(token: 'OLDER-2')

      expect { task.invoke }.to output(/copied 1, already present 0, response codes set 1/).to_stdout

      payment.reload
      expect(payment.metadata['payu']).to eq('token' => 'OLDER-2', 'payment_url' => 'https://older.example/pay')
      expect(payment.response_code).to eq('OLDER-2')
    end

    it 'is re-runnable' do
      legacy_payment(token: 'LEGACY-3')
      task.invoke
      task.reenable

      expect { task.invoke }.to output(/copied 0, already present 1, response codes set 0/).to_stdout
    end
  end
end
