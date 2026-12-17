# frozen_string_literal: true

module SpreePayu
  # "Pay again" for a placed order that is still unpaid (5.x
  # Verona::Orders::RetryPayment): resumes the PayU payment the buyer has not
  # paid yet, or, when that one is gone (canceled at PayU, voided), starts a new
  # PayU payment for what is still owed and returns its PayU page.
  class RetryPayment
    Result = Data.define(:success, :redirect_url, :error)

    def self.call(order:)
      new(order: order).call
    end

    def self.available?(order:)
      new(order: order).available?
    end

    def initialize(order:)
      @order = order
    end

    def available?
      retryable? && retry_payment_method.present?
    end

    def call
      return failure(:unavailable) unless retryable?

      sync_pending_payu_payment
      return failure(:unavailable) unless retryable?

      existing_url = existing_pending_redirect_url
      return success(existing_url) if existing_url.present?

      payment_method = retry_payment_method
      return failure(:unavailable) unless payment_method

      redirect_url = create_gateway_payment!(payment_method)
      redirect_url.present? ? success(redirect_url) : failure(:error)
    rescue StandardError => e
      Rails.logger.error("[spree_payu] retry payment failed for order #{order&.number}: #{e.message}")
      failure(:error)
    end

    private

    attr_reader :order

    def retryable?
      order.present? &&
        order.completed? &&
        !order.canceled? &&
        order.payment_required? &&
        order.payment_status != 'paid' &&
        order.outstanding_balance.positive?
    end

    def sync_pending_payu_payment
      return if existing_pending_redirect_url.blank?

      order.reload if SyncPaymentStatus.call(order: order)
    end

    def existing_pending_redirect_url
      pending_payment = order.payments.where(status: SpreePayu.config.awaiting_statuses).reorder(:id).last
      GatewayRedirect.redirect_url(pending_payment)
    end

    def retry_payment_method
      method = order.payments.reorder(:id).last&.payment_method
      return method if method&.active? &&
                       GatewayRedirect.external_gateway?(method) &&
                       method.available_for_order?(order)

      nil
    end

    # The new payment is saved first and PayU is called only after it
    # committed (RegisterPayment), so a rollback never leaves an orphan order at
    # PayU. When PayU gives no payment page the new payment is removed and the
    # earlier ones stay as they were - what the 5.x transaction rollback did.
    def create_gateway_payment!(payment_method)
      payment = DeferredRegistration.during do
        ::Spree::Payment.transaction do
          order.payments.create!(payment_method: payment_method, amount: order.outstanding_balance).tap(&:pend!)
        end
      end

      url = RegisterPayment.call(payment: payment)
      if url.blank?
        payment.destroy!
        return
      end

      invalidate_unfinished_payments!(except: payment)
      SpreePayu::OrderRefresh.call(order.reload)
      url
    end

    def invalidate_unfinished_payments!(except:)
      order.payments.where(status: SpreePayu.config.awaiting_statuses).where.not(id: except.id).find_each(&:invalidate!)
    end

    def success(redirect_url)
      Result.new(success: true, redirect_url: redirect_url, error: nil)
    end

    def failure(error)
      Result.new(success: false, redirect_url: nil, error: error)
    end
  end
end
