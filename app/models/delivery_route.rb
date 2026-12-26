class DeliveryRoute < ApplicationRecord
  has_one :route_reconciliation, dependent: :restrict_with_error
  include TenantScoped

  STATUSES = %w[draft published in_progress completed cancelled].freeze
  STATUS_LABELS = {
    "draft" => "Borrador",
    "published" => "Publicada",
    "in_progress" => "En curso",
    "completed" => "Finalizada",
    "cancelled" => "Cancelada"
  }.freeze

  ORIGIN_TYPES = %w[depot first_stop].freeze

  belongs_to :driver, class_name: "User", optional: true
  belongs_to :vehicle, optional: true
  has_many :stops, -> { order(:position, :id) }, dependent: :nullify
  has_many :sync_operations, dependent: :nullify
  has_many :route_load_movements, dependent: :restrict_with_error
  has_many :water_payments, dependent: :restrict_with_error
  has_many :incidents, -> { order(reported_at: :desc, id: :desc) }, dependent: :destroy
  has_many :delivery_route_events, -> { order(occurred_at: :desc, id: :desc) }, dependent: :destroy

  validates :scheduled_date, presence: true
  validates :status, inclusion: { in: STATUSES }
  validates :origin_type, inclusion: { in: ORIGIN_TYPES }
  validates :departure_time, format: { with: /\A([01]\d|2[0-3]):[0-5]\d\z/ }
  validate :validate_driver_and_vehicle_tenant

  scope :for_date, ->(date) { where(scheduled_date: date) }
  scope :active, -> { where.not(status: "cancelled") }
  scope :visible_to_driver, -> { where(status: %w[published in_progress completed]) }

  def self.build_day_totals(routes)
    operational_stops = routes.flat_map(&:stops).reject { |stop| stop.status == "skipped" }
    total_stops = operational_stops.size
    closed_stops = operational_stops.count(&:closed?)

    totals = {
      water_enabled: routes.first&.company&.water_enabled? || operational_stops.any? { |stop| stop.water_planned_20l.positive? || stop.water_planned_12l.positive? || stop.water_returned_20l.positive? || stop.water_returned_12l.positive? },
      routes_count: routes.size,
      draft_routes: routes.count { |r| r.status == "draft" },
      published_routes: routes.count { |r| r.status == "published" },
      in_progress_routes: routes.count { |r| r.status == "in_progress" },
      completed_routes: routes.count { |r| r.status == "completed" },
      total_stops: total_stops,
      closed_stops: closed_stops,
      pending_stops: operational_stops.count { |s| s.status == "pending" },
      delivered_stops: operational_stops.count { |s| s.status == "delivered" },
      partially_delivered_stops: operational_stops.count { |s| s.status == "partially_delivered" },
      not_delivered_stops: operational_stops.count { |s| s.status == "not_delivered" },
      rescheduled_stops: operational_stops.count { |s| s.status == "rescheduled" },
      progress_pct: total_stops.positive? ? ((closed_stops.to_f / total_stops) * 100).round : 0,
      amount_to_collect: operational_stops.sum { |s| s.amount_to_collect.to_d },
      collected_amount: operational_stops.sum { |s| s.collected_amount.to_d },
      water_delivered_20l: operational_stops.sum(&:water_delivered_20l),
      water_delivered_12l: operational_stops.sum(&:water_delivered_12l),
      water_returned_20l: operational_stops.sum(&:water_returned_20l),
      water_returned_12l: operational_stops.sum(&:water_returned_12l)
    }
    if routes.first&.company&.water_delivery?
      ActiveRecord::Associations::Preloader.new(records: operational_stops, associations: :stop_product_lines).call
      product_summary = Water::OperationalProductSummary.new(operational_stops)
      payments = routes.first.company.water_payments.where(delivery_route_id: routes.map(&:id), source: "driver")
      cash = payments.where(method: "cash", status: "confirmed").sum(:amount)
      transfer_confirmed = payments.where(method: "transfer", status: "confirmed").sum(:amount)
      transfer_pending = payments.where(method: "transfer", status: "pending").sum(:amount)
      totals.merge!(water_delivery: true,
        no_purchase_stops: operational_stops.count { |s| s.status == "no_purchase" },
        water_sales: product_summary.delivered_value,
        water_planned_sales: product_summary.planned_value,
        water_products: product_summary.delivered,
        water_cash: cash, water_transfer_confirmed: transfer_confirmed,
        water_transfer_pending: transfer_pending,
        collected_amount: cash + transfer_confirmed)
    end
    totals
  end

  def display_name
    return name if name.present?
    driver ? "Ruta de #{driver.name}" : "Ruta sin Repartidor ##{id}"
  end

  def driver_color
    driver&.color || "#2362d4"
  end

  def total_packages
    stops.sum { |s| s.packages_count.to_i }
  end

  def total_weight_kg
    stops.sum { |s| s.weight_kg.to_d }
  end

  def total_amount_to_collect
    stops.sum { |s| s.amount_to_collect.to_d }
  end

  def total_collected_amount
    stops.sum { |s| s.collected_amount.to_d }
  end

  def completed_stops_count
    stops.count(&:closed?)
  end

  def exceeds_capacity?
    return false unless vehicle.present?
    (vehicle.capacity_packages.present? && total_packages > vehicle.capacity_packages) ||
      (vehicle.capacity_weight_kg.present? && total_weight_kg > vehicle.capacity_weight_kg)
  end

  def editable?
    %w[draft published].include?(status)
  end

  def publication_errors
    problems = []
    problems << "Asigná un repartidor" if driver.blank? || !driver.active?
    vehicle_required = company.use_vehicles? && !company.water_delivery? && vehicle.blank?
    vehicle_unavailable = vehicle.present? && vehicle.status != "active" && (company.water_delivery? || company.use_vehicles?)
    if vehicle_required || vehicle_unavailable
      problems << "Asigná un vehículo activo"
    end
    operational_stops = stops.reject { |stop| stop.status == "skipped" }
    problems << "Agregá al menos una parada" if operational_stops.empty?
    problems << "Revisá ubicaciones sin confirmar" if !company.water_delivery? && operational_stops.any? { |stop| stop.customer.location_status != "confirmed" || !stop.customer.located? }
    problems << "Corregí paradas de otra fecha" if operational_stops.any? { |stop| stop.scheduled_date != scheduled_date }
    conflicts = company.delivery_routes.for_date(scheduled_date).where(status: %w[published in_progress]).where.not(id: id)
    problems << "El repartidor ya tiene otra ruta publicada" if driver_id.present? && conflicts.where(driver_id: driver_id).exists?
    problems << "El vehículo ya tiene otra ruta publicada" if vehicle_id.present? && conflicts.where(vehicle_id: vehicle_id).exists?
    problems
  end

  def recalculate_estimates!
    Routing::RouteEstimator.new(self).call
  end

  def record_event!(kind:, description:, actor: nil, occurred_at: Time.current, metadata: {})
    delivery_route_events.create!(
      company_id: company_id,
      actor: actor,
      actor_name: actor&.name || "Sistema",
      driver: driver,
      driver_name: driver&.name || "Sin repartidor",
      vehicle_label: vehicle&.display_name,
      kind: kind,
      description: description,
      metadata: metadata,
      occurred_at: occurred_at
    )
  end

  private

  def validate_driver_and_vehicle_tenant
    if driver.present? && driver.company_id != company_id
      errors.add(:driver, "debe pertenecer a la misma empresa")
    end
    if vehicle.present? && vehicle.company_id != company_id
      errors.add(:vehicle, "debe pertenecer a la misma empresa")
    end
  end
end
