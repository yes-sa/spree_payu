require 'faraday'
require 'bigdecimal'
require 'socket'

module Spree
  # PayU (REST API v2.1) as a Spree 6 payment method.
  #
  # The flow is the one the shop had on Spree 5 (owner ruling D4): the order is
  # placed first, the buyer then pays on PayU's page, and PayU's notification
  # confirms the payment. So this is a *direct* payment method in Spree 6 terms
  # (no payment session):
  #
  # 1. The storefront adds a payment for this method to the cart
  #    (POST /api/v3/store/carts/:id/payments) and completes the cart.
  # 2. Carts::Complete processes the payment outside any DB transaction. The
  #    method captures manually, so Spree calls #authorize, which registers the
  #    order at PayU (POST /api/v2_1/orders) and answers success: the payment
  #    is `pending` and the order is placed, unpaid, exactly as before.
  # 3. The storefront reads the PayU redirect URL from
  #    POST /api/v3/store/orders/:id/payu_payment and sends the buyer there.
  # 4. PayU posts its notification to notifyUrl (/gateway/payu/comeback/...),
  #    SpreePayu::ProcessNotification checks it and #verify_transaction settles
  #    the payment (COMPLETED -> completed, CANCELED -> void).
  #
  # Capture, void, cancel and credit never call PayU, as on Spree 5: a refund
  # recorded in Spree does not return money at PayU (owner ruling D4).
  class Gateway::Payu < PaymentMethod
    class GatewayPayuError < StandardError; end

    # Gateway verbs receive a Spree::Money. The amounts PayU gets are computed
    # from the order and the payment, never from this argument.
    self.accepts_money_amounts = true

    preference :payu_client_id, :string
    preference :payu_pos_id, :string
    preference :payu_second_key, :password
    preference :payu_pay_methods_type, :string
    preference :payu_pay_methods_value, :string
    preference :payu_client_secret, :password
    preference :test_mode, :boolean, default: false
    preference :return_url, :string, default: 'http://localhost:3000'
    preference :return_status_url, :string, default: 'http://localhost:3000'
    preference :max_payment_amount, :integer
    preference :min_payment_amount, :integer

    SANDBOX_HOST = 'https://secure.snd.payu.com'.freeze
    PRODUCTION_HOST = 'https://secure.payu.com'.freeze

    def self.third_party?
      true
    end

    def provider_class
      self.class
    end

    def payment_source_class
      nil
    end

    def payment_profiles_supported?
      false
    end

    def source_required?
      false
    end

    # No Spree payment session: the order is placed before the buyer pays.
    def session_required?
      false
    end

    # PayU decides when the money moves, never Spree: not at placement (that
    # would mark an unpaid order paid) and not at dispatch.
    def resolved_capture_method
      'manual'
    end

    # The 5.x `authorize` returned an OAuth token; it is also the gateway verb
    # Spree 6 calls when the order is placed. Without arguments it still returns
    # the token, so existing callers keep working.
    def authorize(*args)
      return access_token if args.empty?

      authorize_payment(*args)
    end

    # Spree::Payments::Process calls this while completing the cart, outside any
    # DB transaction. Registering at PayU here keeps a single PayU order per
    # payment. A refusal from PayU does not fail the checkout: the order is
    # placed with an unregistered pending payment, as on Spree 5, and the
    # registration is retried when the storefront asks for the redirect URL.
    def authorize_payment(_amount, _source = nil, options = {})
      payment = payment_from_options(options)
      SpreePayu::RegisterPayment.call(payment: payment) if payment

      billing_response(true, 'PayU payment created')
    end

    # Payments added by staff process through this when the method charges at
    # once. Nothing to charge: the buyer pays the PayU link.
    def purchase(_amount, _source = nil, _options = {})
      billing_response(true, 'PayU payment created')
    end

    # Settles a payment of a canceled order. PayU is not called (as on 5.x).
    def cancel(_response_code = nil, _payment = nil, refund: true)
      billing_response(true, 'Spree order has been canceled.')
    end

    def amount(amount)
      (BigDecimal(amount.to_s) * BigDecimal('100')).to_i.to_s
    end

    # Refunds are recorded in Spree only; PayU is not called (as on 5.x).
    def credit(_credit_amount, _response_code = nil, _options = {})
      billing_response(true, 'Refund successful')
    end

    def api_host
      preferred_test_mode ? SANDBOX_HOST : PRODUCTION_HOST
    end

    def order_url
      "#{api_host}/api/v2_1/orders"
    end

    def register_order(order, payment_id, gateway_id)
      return if order.blank? || payment_id.blank? || gateway_id.blank?

      payment = order.payments.find payment_id

      conn = Faraday.new(url: order_url) do |faraday|
        faraday.adapter Faraday.default_adapter
        faraday.request :authorization, 'Bearer', access_token
      end

      response = conn.post do |req|
        req.headers['Content-Type'] = 'application/json'
        req.body = register_order_payload(order, payment, gateway_id).to_json
      end

      if (200..303).include? response.status
        response_body = JSON.parse(response.body)
        Rails.logger.debug("create order - #{response.inspect}")
        payment.payu.register(
          token: response_body['orderId'],
          payment_url: response_body['redirectUri'] + "&lang=#{language(order.store)}"
        )
      else
        raise GatewayPayuError, "register_order #{order.id}, payment_id: #{payment_id} failed => #{response.inspect}"
      end
    rescue GatewayPayuError, Faraday::Error, JSON::ParserError => e
      SpreePayu.report(e, order_id: order&.id, payment_id: payment_id)
      nil
    end

    def register_order_payload(order, payment, gateway_id)
      ip_address = order.last_ip_address || Socket.ip_address_list.find { |ai| ai.ipv4? && !ai.ipv4_loopback? }.ip_address
      payload = {
                  customerIp: ip_address,
                  merchantPosId: preferred_payu_pos_id,
                  description: order.number,
                  currencyCode: order.currency,
                  totalAmount: amount(order.total),
                  products: items_payload(order.line_items),
                  continueUrl: "#{return_base_url}/orders/#{order.number}",
                  notifyUrl: "#{notify_base_url}/gateway/payu/comeback/#{gateway_id}/#{order.id}",
                  extOrderId: "#{order.number}|#{payment.number}",
                  buyer: {
                    email: order.email,
                    phone: order.bill_address&.phone,
                    firstName: order.bill_address&.first_name,
                    lastName: order.bill_address&.last_name,
                    language: language(order.store),
                    delivery: {
                      street: order.ship_address&.address1,
                      postalCode: order.ship_address&.postal_code,
                      city: order.ship_address&.city,
                      countryCode: order.ship_address&.country&.iso
                    }
                  }
                }
      if preferred_payu_pay_methods_type.present? && preferred_payu_pay_methods_value.present?
        pay_methods = {
          payMethods: {
            payMethod: {
              type: preferred_payu_pay_methods_type,
              value: preferred_payu_pay_methods_value,
              amount: amount(order.total)
            }
          }
        }
        payload.merge!(pay_methods)
      end
      payload
    end

    def items_payload(line_items)
      line_items.map do |item|
        {
          quantity: item.quantity,
          unitPrice: amount(item.price),
          name: item.name
        }
      end
    end

    def authorize_url
      "#{api_host}/pl/standard/user/oauth/authorize"
    end

    # https://developers.payu.com/europe/api#tag/Authorize/operation/oauth
    def access_token
      conn = Faraday.new(url: authorize_url) do |faraday|
        faraday.adapter Faraday.default_adapter
      end

      authorize_payload = {
        grant_type: 'client_credentials',
        client_id: preferred_payu_client_id&.to_i,
        client_secret: preferred_payu_client_secret
      }

      response = conn.post do |req|
        req.headers['Content-Type'] = 'application/x-www-form-urlencoded'
        req.body = URI.encode_www_form(authorize_payload)
      end

      if response.success?
        response_body = JSON.parse(response.body)
        response_body['access_token']
      else
        raise GatewayPayuError, "Token: #{response.inspect}"
      end
    rescue GatewayPayuError, Faraday::Error, JSON::ParserError => e
      SpreePayu.report(e, payment_method_id: id)
      nil
    end

    def verify_url(payu_order_id)
      "#{order_url}/#{payu_order_id}/captures"
    end

    # Applies a PayU order status to the payment. The values must come from
    # PayU itself (SpreePayu::FetchOrder), never from the notification body.
    #
    # PENDING                  nothing to do yet
    # WAITING_FOR_CONFIRMATION confirms the order at PayU (POST .../captures);
    #                          PayU then notifies COMPLETED
    # COMPLETED                payment completed with the amount PayU took
    # CANCELED                 payment void
    #
    # @return [Boolean] whether the status was handled
    def verify_transaction(status, payment, amount, currency, payu_order_id)
      return false if status.blank? || payment.blank? || amount.blank? || currency.blank? || payu_order_id.blank?
      return true if status == 'PENDING'
      return false if !['WAITING_FOR_CONFIRMATION', 'COMPLETED', 'CANCELED'].include?(status)

      float_amount = (amount.to_f / 100).to_f

      if status == 'WAITING_FOR_CONFIRMATION'
        conn = Faraday.new(url: verify_url(payu_order_id)) do |faraday|
          faraday.adapter Faraday.default_adapter
          faraday.request :authorization, 'Bearer', access_token
        end

        response = conn.post do |req|
          req.headers['Content-Type'] = 'application/json'
        end

        if response.success?
          return true
        else
          raise GatewayPayuError, "Verify_transaction #{payment.order_id} failed => #{response.inspect}"
        end
      end

      if payment.can_complete? && status == 'COMPLETED'
        complete_payment!(payment, float_amount, payu_order_id)
      elsif status == 'CANCELED'
        payment.void! if payment.can_void?
      end

      payment.payu.record_settlement(order_id: payu_order_id, currency: currency, amount: amount)
      true
    rescue GatewayPayuError, Faraday::Error => e
      SpreePayu.report(e, payment_id: payment&.id, payu_order_id: payu_order_id)
      false
    end

    def transactions_url(payu_order_id)
      "#{order_url}/#{payu_order_id}/transactions"
    end

    def fetch_transaction_pay_method(payu_order_id)
      conn = Faraday.new(url: transactions_url(payu_order_id)) do |faraday|
        faraday.adapter Faraday.default_adapter
        faraday.request :authorization, 'Bearer', access_token
      end

      response = conn.get do |req|
        req.headers['Content-Type'] = 'application/json'
      end
      raise GatewayPayuError, "Fetch transaction pay method for #{payu_order_id} failed => #{response.inspect}" unless response.success?

      body = JSON.parse(response.body)
      pay_method_code = body.dig('transactions', -1, 'payMethod', 'value')
      payment_flow = body.dig('transactions', -1, 'paymentFlow')

      ::MethodMapperService.name_for(pay_method_code, payment_flow).presence
    rescue GatewayPayuError, Faraday::Error, JSON::ParserError => e
      SpreePayu.report(e, payu_order_id: payu_order_id)
      nil
    end

    # Spree's generic webhook endpoint (POST /api/v3/webhooks/payments/:id)
    # calls this. The notifyUrl PayU gets points at the comeback route instead,
    # which answers PayU synchronously; this path exists so a notification sent
    # to the generic endpoint is never lost: a bad signature answers 401, a good
    # one is processed by a job (retried while PayU is unreachable) and
    # acknowledged with 200.
    def parse_webhook_event(raw_body, headers)
      payu_order_id = (JSON.parse(raw_body.to_s).dig('order', 'orderId') rescue nil)
      return nil if payu_order_id.blank?

      payment = Spree::Payment.find_by_payu_token(payu_order_id)
      return nil if payment.nil? || payment.payment_method_id != id

      signature = headers['OpenPayU-Signature']
      result = SpreePayu::NotificationSignature.call(header: signature, raw_body: raw_body, second_key: preferred_payu_second_key)
      raise WebhookSignatureError, "invalid OpenPayU-Signature (#{result.reason})" unless result.valid?

      SpreePayu::ProcessNotificationJob.perform_later(raw_body.to_s, signature.to_s)
      nil
    end

    def language(store)
      locale = store&.default_locale.presence || I18n.locale
      locale.to_s.split(/[-_]/).first.presence&.downcase || 'en'
    end

    def actions
      %w[capture void]
    end

    def can_capture?(payment)
      %w[checkout pending].include?(payment.status)
    end

    def can_void?(payment)
      payment.status != 'void'
    end

    # Staff capture from the dashboard records the payment as paid; PayU is
    # not called (as on 5.x).
    def capture(*)
      simulated_successful_billing_response
    end

    def void(*)
      simulated_successful_billing_response
    end

    private

    def return_base_url
      SpreePayu.config.resolve_return_base_url(self)
    end

    def notify_base_url
      SpreePayu.config.resolve_notify_base_url(self)
    end

    def payment_from_options(options)
      prefixed_id = options.to_h.with_indifferent_access[:payment_prefixed_id]
      return if prefixed_id.blank?

      payments.find_by_prefix_id(prefixed_id)
    end

    # What 5.x did with `payment.amount = float_amount; payment.complete`: the
    # payment takes the amount PayU reports and becomes completed, with the
    # capture event Spree 6 counts money from. No gateway call.
    def complete_payment!(payment, float_amount, payu_order_id)
      payment.with_lock do
        next unless payment.can_complete?

        if payment.amount.to_d != float_amount.to_d
          payment.skip_amount_limit = true
          payment.update!(amount: float_amount)
        end
        payment.confirm!(captured: true, capture_reference: payu_order_id)
      end
    end

    def simulated_successful_billing_response
      billing_response(true, '', {}, {})
    end

    def billing_response(success, message, params = {}, options = {})
      Spree::PaymentResponse.new(success, message, params, options)
    end
  end
end
