module SpreePayu
  class Engine < Rails::Engine
    require 'spree/core'

    engine_name 'spree_payu'

    # Spree core assigns config.spree.payment_methods in its own after_initialize,
    # which runs before this one (spree_core loads first).
    config.after_initialize do |app|
      SpreePayu::PAYMENT_METHOD_CLASS_NAMES.each do |class_name|
        klass = class_name.constantize
        app.config.spree.payment_methods << klass unless app.config.spree.payment_methods.include?(klass)
      end
    end

    def self.activate
      Dir.glob(File.join(File.dirname(__FILE__), '../../app/**/*_decorator*.rb')).sort.each do |c|
        Rails.configuration.cache_classes ? require(c) : load(c)
      end
    end

    config.to_prepare(&method(:activate).to_proc)
  end
end
