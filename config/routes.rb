Spree::Core::Engine.add_routes do
  # PayU notifications (notifyUrl). Same paths as 5.x: every PayU order already
  # registered carries one of them.
  post '/gateway/payu/comeback/:gateway_id/:order_id' => 'spree_payu/notifications#create', as: :payu_comeback
  post '/gateway/payu_installment/comeback/:gateway_id/:order_id' => 'spree_payu/notifications#create', as: :payu_installment_comeback
  post '/gateway/paypo/comeback/:gateway_id/:order_id' => 'spree_payu/notifications#create', as: :paypo_comeback

  namespace :api, defaults: { format: 'json' } do
    namespace :v3 do
      namespace :store do
        resources :orders, only: [] do
          resource :payu_payment, only: [:show, :create], controller: 'orders/payu_payments' do
            post :sync
            post :retry, action: :retry_payment
          end
        end
      end
    end
  end
end
