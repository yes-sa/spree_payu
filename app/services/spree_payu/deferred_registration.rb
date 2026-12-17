# frozen_string_literal: true

module SpreePayu
  # A PayU payment saved on a placed order registers itself at PayU after
  # commit. Inside `during` that is skipped, for a caller that registers the
  # payment itself (5.x Verona::Payu::DeferredRegistration).
  module DeferredRegistration
    KEY = :spree_payu_deferred_registration

    class << self
      def active?
        ActiveSupport::IsolatedExecutionState[KEY] == true
      end

      def during
        previous = ActiveSupport::IsolatedExecutionState[KEY]
        ActiveSupport::IsolatedExecutionState[KEY] = true
        yield
      ensure
        ActiveSupport::IsolatedExecutionState[KEY] = previous
      end
    end
  end
end
