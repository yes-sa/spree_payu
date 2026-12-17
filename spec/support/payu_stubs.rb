# frozen_string_literal: true

# Stubbed PayU sandbox endpoints (https://secure.snd.payu.com). Nothing here
# reaches PayU: WebMock refuses every unstubbed request.
module PayuStubs
  SANDBOX = 'https://secure.snd.payu.com'

  def stub_payu_oauth(token: 'access-token')
    stub_request(:post, "#{SANDBOX}/pl/standard/user/oauth/authorize")
      .to_return(status: 200, body: { access_token: token, token_type: 'bearer', expires_in: 43_199 }.to_json,
                 headers: { 'Content-Type' => 'application/json' })
  end

  def stub_payu_create_order(order_id: 'PAYU-ORDER-1', redirect_uri: 'https://merch-prod.snd.payu.com/pay/?orderId=PAYU-ORDER-1&token=abc', status: 302)
    stub_request(:post, "#{SANDBOX}/api/v2_1/orders")
      .to_return(status: status,
                 body: { status: { statusCode: 'SUCCESS' }, redirectUri: redirect_uri, orderId: order_id }.to_json,
                 headers: { 'Content-Type' => 'application/json' })
  end

  def stub_payu_create_order_failure(status: 500)
    stub_request(:post, "#{SANDBOX}/api/v2_1/orders").to_return(status: status, body: { status: { statusCode: 'ERROR_INTERNAL' } }.to_json)
  end

  def stub_payu_retrieve_order(order_id:, status:, total_amount: '2000', currency: 'PLN', http_status: 200)
    stub_request(:get, "#{SANDBOX}/api/v2_1/orders/#{order_id}")
      .to_return(status: http_status,
                 body: { orders: [{ orderId: order_id, status: status, totalAmount: total_amount, currencyCode: currency }],
                         status: { statusCode: 'SUCCESS' } }.to_json,
                 headers: { 'Content-Type' => 'application/json' })
  end

  def stub_payu_transactions(order_id:, pay_method: 'blik', payment_flow: nil)
    transaction = { payMethod: { value: pay_method } }
    transaction[:paymentFlow] = payment_flow if payment_flow
    stub_request(:get, "#{SANDBOX}/api/v2_1/orders/#{order_id}/transactions")
      .to_return(status: 200, body: { transactions: [transaction] }.to_json, headers: { 'Content-Type' => 'application/json' })
  end

  def stub_payu_capture(order_id:, http_status: 200)
    stub_request(:post, "#{SANDBOX}/api/v2_1/orders/#{order_id}/captures")
      .to_return(status: http_status, body: { status: { statusCode: 'SUCCESS' } }.to_json)
  end

  def payu_signature_header(body, second_key: 'second-key', algorithm: 'MD5')
    digest = { 'MD5' => Digest::MD5, 'SHA-256' => Digest::SHA256 }.fetch(algorithm)
    "sender=checkout;signature=#{digest.hexdigest(body + second_key)};algorithm=#{algorithm};content=DOCUMENT"
  end

  def payu_notification_body(order_id:, status: 'COMPLETED', total_amount: '2000', currency: 'PLN', ext_order_id: 'R1|R1-P1')
    {
      order: {
        orderId: order_id, extOrderId: ext_order_id, orderCreateDate: '2026-12-17T10:00:00.000+01:00',
        notifyUrl: 'https://api.example.com/gateway/payu/comeback/1/1', customerIp: '127.0.0.1',
        merchantPosId: '300746', description: 'R1', currencyCode: currency, totalAmount: total_amount,
        status: status, products: [{ name: 'Ring', unitPrice: total_amount, quantity: '1' }]
      },
      localReceiptDateTime: '2026-12-17T10:01:00.000+01:00',
      properties: [{ name: 'PAYMENT_ID', value: '1234' }]
    }.to_json
  end
end

RSpec.configure do |config|
  config.include PayuStubs
end
