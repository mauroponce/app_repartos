class Stop < ApplicationRecord
  include TenantScoped
  include TimeWindowable

  STATUSES = %w[pending visited delivered no_purchase partially_delivered not_delivered rescheduled skipped].freeze
  STATUS_LABELS = {
    "pending" => "Pendiente",
    "visited" => "Visita realizada",
    "delivered" => "Entregado",
    "no_purchase" => "Visitado sin compra",
    "partially_delivered" => "Entrega parcial",
    "not_delivered" => "No entregado",
    "rescheduled" => "Reprogramado",
    "skipped" => "Omitido"
  }.freeze

  FAILURE_REASONS = {
    "absent" => "Ausente / No atiende",
    "closed" => "Comercio cerrado",
    "rejected" => "Rechazó el pedido",
    "address_not_found" => "Domicilio no encontrado",
    "other" => "Otro motivo"
  }.freeze

  PAYMENT_METHODS = {
    "cash" => "Efectivo",
    "transfer" => "Transferencia",
    "check" => "Cheque",
    "other" => "Otro"
  }.freeze

  belongs_to :delivery_route, optional: true
  belongs_to :customer
  belongs_to :customer_schedule, optional: true
  belongs_to :water_usual_driver, class_name: "User", optional: true
  belongs_to :closed_by, class_name: "User", optional: true
  has_many :stop_product_lines, dependent: :destroy
  has_many :stop_evidences, dependent: :destroy
  has_many :deliveries, dependent: :restrict_with_error
  has_many :delivery_attempts, dependent: :restrict_with_error
  has_many :attempted_deliveries, through: :delivery_attempts, source: :delivery
  has_many :sync_operations, dependent: :nullify
  has_many :incidents, -> { order(reported_at: :desc, id: :desc) }, dependent: :nullify
  has_many :water_closure_corrections, dependent: :restrict_with_error
  has_many :water_container_movements, dependent: :restrict_with_error
  has_many :water_account_entries, dependent: :restrict_with_error
  has_many :water_payments, dependent: :restrict_with_error
  has_one :resolution, class_name: "StopResolution", foreign_key: :original_stop_id, dependent: :restrict_with_error
  has_many :source_resolutions, class_name: "StopResolution", foreign_key: :target_stop_id, dependent: :restrict_with_error

  validates :scheduled_date, presence: true
  validates :status, inclusion: { in: STATUSES }
  validates :position, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :postponement_count, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :postponement_time, format: { with: /\A(?:[01]\d|2[0-3]):[0-5]\d\z/ }, allow_blank: true
  validates :failure_reason, inclusion: { in: FAILURE_REASONS.keys }, allow_blank: true
  validates :payment_method, inclusion: { in: PAYMENT_METHODS.keys }, allow_blank: true
  validates :packages_count, numericality: { only_integer: true, greater_than_or_equal_to: 0 }, allow_nil: true
  validates :weight_kg, :amount_to_collect, :collected_amount, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validates :water_planned_20l, :water_planned_12l, :water_delivered_20l, :water_delivered_12l,
    :water_returned_20l, :water_returned_12l, :water_pending_20l_count, :water_pending_12l_count,
    numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :water_unit_price_20l, :water_unit_price_12l, numericality: { greater_than_or_equal_to: 0 }, allow_nil: true
  validate :water_usual_driver_belongs_to_same_company, on: :create
  validate :customer_belongs_to_same_company
  validate :delivery_route_belongs_to_same_company
  validate :delivery_route_matches_scheduled_date
  validate :collection_has_consistent_payment_method
  validate :no_purchase_requires_water_profile
  validate :water_plan_uses_enabled_sizes
  validate :catalog_only_requires_dynamic_delivery, on: :create
  validate :legacy_water_delivery_within_plan
  validate :frozen_water_prices, on: :update
  validates :water_plan_source, inclusion: { in: %w[manual automatic] }
  attr_accessor :dynamic_delivery_mode_override
  attr_accessor :catalog_only_mode_override

  before_validation :set_dynamic_delivery_mode, on: :create
  before_validation :set_catalog_only_mode, on: :create
  before_update :mark_manually_changed_water_plan
  before_update :clear_pending_postponement, if: :closing_pending_postponement?
  before_save :snapshot_visit_location, if: :snapshot_visit_location?
  after_save :sync_legacy_product_lines

  def set_dynamic_delivery_mode
    self.dynamic_delivery_required = dynamic_delivery_mode_override.nil? ? DriverSync::DynamicDelivery.enabled_for_company?(company) : dynamic_delivery_mode_override
  end
  private :set_dynamic_delivery_mode

  def set_catalog_only_mode
    self.catalog_only = catalog_only_mode_override.nil? ? company&.water_catalog_only? : catalog_only_mode_override
  end
  private :set_catalog_only_mode

  scope :for_date, ->(date) { where(scheduled_date: date) }
  scope :unassigned, -> { where(delivery_route_id: nil).where.not(status: "skipped") }
  scope :active_for_day, -> { where.not(status: "skipped") }
  scope :ordered, -> { order(:position, :id) }

  def closed?
    %w[visited delivered no_purchase partially_delivered not_delivered rescheduled].include?(status)
  end

  def pending_revisit?
    status == "pending" && postponed_at.present?
  end

  def planning_usual_driver
    return customer.usual_driver unless company&.water_delivery?
    return water_usual_driver if water_schedule_snapshot?
    return customer.usual_driver if one_off?

    nil
  end

  def one_off?
    customer_schedule_id.nil?
  end

  def coordinates
    visit_coordinates if visit_navigation_coordinates?
  end

  def visit_address
    current_customer_location? ? customer.full_address : address_snapshot.presence || customer.full_address
  end

  def visit_address_details
    current_customer_location? ? customer.address_details : address_details_snapshot
  end

  def visit_province
    current_customer_location? ? customer.locality.province_name : province_snapshot.presence || customer.locality.province_name
  end

  def visit_latitude
    current_customer_location? ? customer.latitude : latitude_snapshot
  end

  def visit_longitude
    current_customer_location? ? customer.longitude : longitude_snapshot
  end

  def visit_location_status
    current_customer_location? ? customer.location_status : location_status_snapshot
  end

  def visit_location_precision
    current_customer_location? ? customer.location_precision : location_precision_snapshot
  end

  def visit_coordinates
    return nil unless visit_latitude && visit_longitude

    [ visit_latitude.to_f, visit_longitude.to_f ]
  end

  def visit_navigation_coordinates?
    visit_coordinates.present? && visit_location_status == "confirmed" &&
      (visit_location_precision.nil? || %w[manual house_number].include?(visit_location_precision))
  end

  def water_pending_20l
    return water_pending_20l_count if company&.water_delivery?

    [ water_planned_20l - water_delivered_20l, 0 ].max
  end

  def water_pending_12l
    return water_pending_12l_count if company&.water_delivery?

    [ water_planned_12l - water_delivered_12l, 0 ].max
  end

  def water_delivered_value
    return StopProductLines::SaleTotal.for_stop(self) if persisted? && company&.water_delivery?

    water_delivered_20l * water_unit_price_20l.to_d + water_delivered_12l * water_unit_price_12l.to_d
  end

  def water_visit_version
    "#{updated_at&.iso8601(6)}:#{customer.updated_at&.iso8601(6)}"
  end

  def legacy_water_delivery_within_plan
    return if company&.water_delivery?

    [ 20, 12 ].each do |size|
      if public_send("water_delivered_#{size}l").to_i > public_send("water_planned_#{size}l").to_i
        errors.add("water_delivered_#{size}l", "no puede superar la cantidad prevista")
      end
    end
  end

  def water_pending_value
    if catalog_only?
      return stop_product_lines.where(operational: true).to_a.sum(BigDecimal("0")) do |line|
        line.pending_quantity * line.unit_price.to_d
      end
    end

    water_pending_20l * water_unit_price_20l.to_d + water_pending_12l * water_unit_price_12l.to_d
  end

  def water_delivered_balance
    [ water_delivered_value - collected_amount.to_d, 0.to_d ].max
  end

  def water_retry_amount
    prepaid_for_pending = [ collected_amount.to_d - water_delivered_value, 0.to_d ].max
    [ water_pending_value - prepaid_for_pending, 0.to_d ].max
  end

  def sync_automatic_water_plan!(attributes)
    @syncing_automatic_water_plan = true
    update!(attributes)
  ensure
    @syncing_automatic_water_plan = false
  end

  def google_maps_url
    destination = if visit_navigation_coordinates?
      "#{visit_latitude},#{visit_longitude}"
    else
      [ visit_address, visit_province, "Argentina" ].compact_blank.join(", ")
    end
    "https://www.google.com/maps/dir/?api=1&destination=#{ERB::Util.url_encode(destination)}"
  end

  def waze_url
    if visit_navigation_coordinates?
      "https://waze.com/ul?ll=#{visit_latitude},#{visit_longitude}&navigate=yes"
    else
      "https://waze.com/ul?q=#{ERB::Util.url_encode([ visit_address, visit_province, 'Argentina' ].compact_blank.join(', '))}&navigate=yes"
    end
  end

  private

  def current_customer_location?
    status == "pending" && (scheduled_date.nil? || company.nil? || scheduled_date >= Time.current.in_time_zone(company.time_zone).to_date)
  end

  def snapshot_visit_location?
    new_record? || (status != "pending" && will_save_change_to_status? &&
      !(address_snapshot.present? && scheduled_date < Time.current.in_time_zone(company.time_zone).to_date && status.in?(%w[rescheduled skipped])))
  end

  def snapshot_visit_location
    self.address_snapshot = customer.full_address
    self.address_details_snapshot = customer.address_details
    self.province_snapshot = customer.locality.province_name
    self.latitude_snapshot = customer.latitude
    self.longitude_snapshot = customer.longitude
    self.location_status_snapshot = customer.location_status
    self.location_precision_snapshot = customer.location_precision
  end

  def closing_pending_postponement?
    postponed_at.present? && will_save_change_to_status? && status != "pending"
  end

  def clear_pending_postponement
    self.postponed_at = nil
    self.postponement_reason = nil
    self.postponement_time = nil
  end

  def sync_legacy_product_lines
    StopProductLines::LegacyAdapter.sync!(self)
  end

  def mark_manually_changed_water_plan
    return unless company&.water_delivery? && water_plan_source == "automatic" && !@syncing_automatic_water_plan

    tracked = %w[water_planned_20l water_planned_12l water_unit_price_20l water_unit_price_12l
      amount_to_collect notes time_window_mode preferred_time window_start window_end]
    self.water_plan_source = "manual" if tracked.any? { |field| will_save_change_to_attribute?(field) }
  end

  def frozen_water_prices
    return unless company&.water_delivery?
    return unless will_save_change_to_water_unit_price_20l? || will_save_change_to_water_unit_price_12l?

    errors.add(:base, "Los precios de una visita ya creada no se pueden modificar")
  end

  def no_purchase_requires_water_profile
    return unless status == "no_purchase" && !company&.water_delivery?

    errors.add(:status, "sin compra sólo corresponde a reparto de agua")
  end

  def water_plan_uses_enabled_sizes
    return unless company&.water_delivery? && status == "pending"

    if catalog_only?
      if water_planned_20l.positive? || water_planned_12l.positive?
        errors.add(:base, "Los productos de esta visita deben cargarse desde el catálogo")
      end
      return
    end

    [ 20, 12 ].each do |size|
      next if company.water_sizes.include?(size) || public_send("water_planned_#{size}l").to_i.zero?

      errors.add("water_planned_#{size}l", "usa un formato no habilitado")
    end
    return unless new_record?

    catalog_sizes = company.catalog_water_sizes
    [ 20, 12 ].each do |size|
      next if public_send("water_planned_#{size}l").to_i.zero? || catalog_sizes.include?(size)

      errors.add("water_planned_#{size}l", "usa un producto eliminado")
    end
  end

  def catalog_only_requires_dynamic_delivery
    return unless catalog_only? && !dynamic_delivery_required?

    errors.add(:dynamic_delivery_required, "debe usar productos del catálogo")
  end

  def collection_has_consistent_payment_method
    if collected_amount.to_d.positive? && payment_method.blank?
      errors.add(:payment_method, "es obligatorio cuando hay un importe cobrado")
    elsif !collected_amount.to_d.positive? && payment_method.present?
      errors.add(:payment_method, "requiere un importe cobrado positivo")
    end
  end

  def water_usual_driver_belongs_to_same_company
    return unless water_usual_driver

    if water_usual_driver.company_id != company_id || !water_usual_driver.driver?
      errors.add(:water_usual_driver, "debe ser un repartidor de la empresa")
    end
  end

  def customer_belongs_to_same_company
    return if customer.blank? || company_id.blank?

    if customer.company_id != company_id
      errors.add(:customer, "debe pertenecer a la misma empresa")
    end
  end

  def delivery_route_belongs_to_same_company
    return if delivery_route.blank? || company_id.blank?

    if delivery_route.company_id != company_id
      errors.add(:delivery_route, "debe pertenecer a la misma empresa")
    end
  end

  def delivery_route_matches_scheduled_date
    return if delivery_route.blank? || scheduled_date.blank?
    errors.add(:delivery_route, "debe tener la misma fecha que la parada") if delivery_route.scheduled_date != scheduled_date
  end
end
