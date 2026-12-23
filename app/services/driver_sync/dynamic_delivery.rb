module DriverSync
  class DynamicDelivery
    def self.enabled_for_company?(company)
      company&.water_delivery? && company.dynamic_delivery_enabled?
    end

    def self.required_for_stop?(stop)
      stop.company.water_delivery? && stop.dynamic_delivery_required?
    end
  end
end
