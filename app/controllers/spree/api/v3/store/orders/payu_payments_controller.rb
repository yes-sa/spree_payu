# frozen_string_literal: true

module Spree
  module Api
    module V3
      module Store
        module Orders
          # The PayU side of a placed order, for the storefront:
          #
          #   GET  /api/v3/store/orders/:order_id/payu_payment        state of the PayU payment
          #   POST /api/v3/store/orders/:order_id/payu_payment        PayU page to send the buyer to
          #                                                           right after placing the order
          #   POST /api/v3/store/orders/:order_id/payu_payment/sync   apply PayU's status (buyer back
          #                                                           on continueUrl)
          #   POST /api/v3/store/orders/:order_id/payu_payment/retry  "pay again" from the account /
          #                                                           order page
          #
          # The order is the customer's own, by JWT or by guest order token, as
          # in Store::OrdersController. An order the caller does not own is not found.
          class PayuPaymentsController < Store::BaseController
            # GET
            def show
              render json: payload
            end

            # POST
            def create
              result = SpreePayu::PaymentRedirect.call(order: order)
              return render_payu_error(result.error) unless result.success

              render json: payload.merge(redirect_url: result.redirect_url)
            end

            # POST /sync
            def sync
              SpreePayu::SyncPaymentStatus.call(order: order)
              render json: payload(order.reload)
            end

            # POST /retry
            def retry_payment
              result = SpreePayu::RetryPayment.call(order: order)
              return render_payu_error(result.error) unless result.success

              render json: payload(order.reload).merge(redirect_url: result.redirect_url)
            end

            private

            def order
              @order ||= begin
                cart_pk = Spree::Cart.decode_own_prefixed_id(params[:order_id])
                if cart_pk
                  order_scope.find_by!(cart_id: cart_pk)
                else
                  order_scope.find_by_prefix_id!(params[:order_id])
                end
              end
            end

            def order_scope
              storefront_access_policy.scope(current_store.orders.complete, token: order_token)
            end

            def payload(record = order)
              payment = payu_payment(record)

              {
                order_id: record.prefixed_id,
                order_number: record.number,
                payment_status: record.payment_status,
                awaiting_payment: SpreePayu::GatewayRedirect.awaiting_external_completion?(record),
                retry_available: SpreePayu::RetryPayment.available?(order: record),
                payment: payment && {
                  id: payment.prefixed_id,
                  number: payment.number,
                  status: payment.status,
                  payment_method_id: payment.payment_method&.prefixed_id,
                  payu_order_id: payment.payu.token,
                  pay_method: payment.payu.pay_method,
                  redirect_url: SpreePayu.config.awaiting_statuses.include?(payment.status) ? payment.payu.payment_url : nil
                }
              }
            end

            # The newest PayU payment of the order, whatever its status.
            def payu_payment(record)
              record.payments.reorder(:id).reverse.find { |payment| payment.payment_method.is_a?(Spree::Gateway::Payu) }
            end

            def render_payu_error(code)
              render_error(
                code: "payu_#{code}",
                message: I18n.t("spree.payu.errors.#{code}", default: code.to_s.humanize),
                status: :unprocessable_content
              )
            end
          end
        end
      end
    end
  end
end
