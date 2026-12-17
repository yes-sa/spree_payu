# frozen_string_literal: true

module SpreePayu
  # Fetches a single order's status from the PayU REST API for the given gateway
  # (GET /api/v2_1/orders/:id). Returns a normalized hash
  # (status/total_amount/currency_code) or nil on any failure.
  class FetchOrder
    def self.call(gateway:, payu_order_id:)
      new(gateway: gateway, payu_order_id: payu_order_id).call
    end

    def initialize(gateway:, payu_order_id:)
      @gateway = gateway
      @payu_order_id = payu_order_id
    end

    def call
      return if payu_order_id.blank?

      response = request_order
      return unless response.success?

      parse(response)
    rescue StandardError => e
      Rails.logger.error("[spree_payu] fetch_order failed for #{payu_order_id}: #{e.message}")
      nil
    end

    private

    attr_reader :gateway, :payu_order_id

    def request_order
      connection.get do |req|
        req.headers['Content-Type'] = 'application/json'
      end
    end

    def connection
      Faraday.new(url: "#{gateway.order_url}/#{payu_order_id}") do |faraday|
        faraday.adapter Faraday.default_adapter
        faraday.request :authorization, 'Bearer', gateway.access_token
      end
    end

    def parse(response)
      body = JSON.parse(response.body)
      payu_order = Array(body['orders']).first || body
      return if payu_order.blank?

      {
        status: payu_order['status'],
        total_amount: payu_order['totalAmount'],
        currency_code: payu_order['currencyCode']
      }
    end
  end
end
