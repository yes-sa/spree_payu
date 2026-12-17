# frozen_string_literal: true

require 'digest'

module SpreePayu
  # Checks the OpenPayU-Signature header of a PayU notification.
  #
  # Header format (PayU docs): "sender=checkout;signature=<hex>;algorithm=MD5;content=DOCUMENT"
  # Expected signature: hexdigest(raw_body + second_key) using the header's algorithm.
  #
  # Returns a Result so callers can log or enforce; this class never raises.
  class NotificationSignature
    ALGORITHMS = {
      'MD5' => Digest::MD5,
      'SHA' => Digest::SHA1,
      'SHA-1' => Digest::SHA1,
      'SHA-256' => Digest::SHA256
    }.freeze

    Result = Struct.new(:valid, :reason, :algorithm, keyword_init: true) do
      def valid? = valid
    end

    def self.call(header:, raw_body:, second_key:)
      new(header: header, raw_body: raw_body, second_key: second_key).call
    end

    def initialize(header:, raw_body:, second_key:)
      @header = header.to_s
      @raw_body = raw_body.to_s
      @second_key = second_key.to_s
    end

    def call
      return result(false, :missing_header) if header.blank?
      return result(false, :missing_second_key) if second_key.blank?

      fields = parse_header
      signature = fields['signature']
      algorithm = fields['algorithm'].to_s.upcase
      digest = ALGORITHMS[algorithm]
      return result(false, :missing_signature, algorithm) if signature.blank?
      return result(false, :unsupported_algorithm, algorithm) unless digest

      expected = digest.hexdigest(raw_body + second_key)
      matches = ActiveSupport::SecurityUtils.secure_compare(expected, signature.downcase)
      result(matches, matches ? :ok : :mismatch, algorithm)
    rescue StandardError => e
      Rails.logger.error("[spree_payu] signature check failed: #{e.class}: #{e.message}")
      result(false, :error)
    end

    private

    attr_reader :header, :raw_body, :second_key

    def parse_header
      header.split(';').filter_map do |pair|
        key, value = pair.split('=', 2)
        [key.strip, value.to_s.strip] if key.present?
      end.to_h
    end

    def result(valid, reason, algorithm = nil)
      Result.new(valid: valid, reason: reason, algorithm: algorithm)
    end
  end
end
