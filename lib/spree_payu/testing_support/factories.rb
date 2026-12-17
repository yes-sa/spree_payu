# frozen_string_literal: true

FactoryBot.define do
  factory :payu_payment_method, class: Spree::Gateway::Payu do
    name { 'PayU' }
    active { true }
    store { Spree::Store.find_by(default: true) || association(:store) }
    preferred_payu_client_id { '300746' }
    preferred_payu_pos_id { '300746' }
    preferred_payu_client_secret { 'client-secret' }
    preferred_payu_second_key { 'second-key' }
    preferred_test_mode { true }
    preferred_return_url { 'https://shop.example.com' }
    preferred_return_status_url { 'https://api.example.com' }

    factory :payu_blik_payment_method do
      name { 'BLIK' }
      preferred_payu_pay_methods_type { 'PBL' }
      preferred_payu_pay_methods_value { 'blik' }
    end
  end

  factory :payu_installment_payment_method, parent: :payu_payment_method, class: Spree::Gateway::PayuInstallment do
    name { 'PayU Raty' }
    preferred_payu_pay_methods_type { 'PBL' }
    preferred_payu_pay_methods_value { 'ai' }
  end

  factory :paypo_payment_method, parent: :payu_payment_method, class: Spree::Gateway::Paypo do
    name { 'PayPo' }
    preferred_payu_pay_methods_type { 'PBL' }
    preferred_payu_pay_methods_value { 'dpp' }
  end
end
