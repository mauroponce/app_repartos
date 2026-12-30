class DeliveryRoute < ApplicationRecord
  has_one :route_reconciliation, dependent: :restrict_with_error
  include TenantScoped

  STATUSES = %w[draft published in_progress completed cancelled].freeze
  STATUS_LABELS = {
    "draft" => "Pendiente de inicio",
    "published" => "Pendiente de inicio",
    "in_progress" => "En reparto",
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
  scope :requiring_manual_reconciliation, -> {
    joins(:company).where(status: "completed")
      .where.not(id: RouteReconciliation.select(:delivery_route_id))
      .where(<<~SQL.squish)
        ((companies.business_type = 'water_delivery' AND (
          EXISTS (SELECT 1 FROM water_payments payments WHERE payments.delivery_route_id = delivery_routes.id
            AND payments.source = 'driver' AND payments.method = 'cash' AND payments.status = 'confirmed' AND payments.amount > 0)
          OR EXISTS (SELECT 1 FROM route_load_movements movements WHERE movements.delivery_route_id = delivery_routes.id)
          OR (companies.load_control_mode <> 'off' AND (
            EXISTS (SELECT 1 FROM stop_product_lines lines JOIN stops ON stops.id = lines.stop_id
              WHERE stops.delivery_route_id = delivery_routes.id AND stops.status <> 'skipped' AND lines.delivered_quantity > 0)
            OR EXISTS (SELECT 1 FROM stops WHERE stops.delivery_route_id = delivery_routes.id AND stops.status <> 'skipped'
              AND (stops.water_returned_20l > 0 OR stops.water_returned_12l > 0))
            OR EXISTS (SELECT 1 FROM sync_operations operations JOIN stops ON stops.id = operations.stop_id
              WHERE stops.delivery_route_id = delivery_routes.id AND stops.status <> 'skipped'
                AND operations.status = 'applied' AND operations.action IN ('close_stop', 'create_sale')
                AND operations.payload->'container_returns' IS NOT NULL
                AND operations.payload->'container_returns' NOT IN ('[]'::jsonb, '{}'::jsonb, 'null'::jsonb))
            OR EXISTS (SELECT 1 FROM water_closure_corrections corrections JOIN stops ON stops.id = corrections.stop_id
              WHERE stops.delivery_route_id = delivery_routes.id AND stops.status <> 'skipped'
                AND corrections.after_state->'returns' IS NOT NULL
                AND corrections.after_state->'returns' NOT IN ('[]'::jsonb, '{}'::jsonb, 'null'::jsonb))
          ))
        )) OR (companies.business_type = 'general_delivery' AND
          EXISTS (SELECT 1 FROM stops WHERE stops.delivery_route_id = delivery_routes.id
            AND stops.status <> 'skipped' AND stops.payment_method = 'cash' AND stops.collected_amount > 0)))
      SQL
  }

  def expected_cash
    if company.water_delivery?
      water_payments.select { |payment| payment.source == "driver" && payment.method == "cash" && payment.status == "confirmed" }.sum(&:amount)
    else
      stops.reject { |stop| stop.status == "skipped" }.select { |stop| stop.payment_method == "cash" }.sum { |stop| stop.collected_amount.to_d }
    end
  end

  def reconciliation_status
    if (reconciliation = route_reconciliation)
      return reconciliation.needs_review? ? :review : :reconciled
    end
    return :not_ready unless status == "completed"

    self.class.requiring_manual_reconciliation.where(id: id).exists? ? :pending : :not_required
  end

  def planning_status_label
    case reconciliation_status
    when :pending, :review then "Rendición pendiente"
    when :reconciled then "Rendida"
    else STATUS_LABELS.fetch(status)
    end
  end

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
    capacity = vehicle || driver&.usual_vehicle
    return false unless capacity
    (capacity.capacity_packages.present? && total_packages > capacity.capacity_packages) ||
      (capacity.capacity_weight_kg.present? && total_weight_kg > capacity.capacity_weight_kg)
  end

  def editable?
    %w[draft published].include?(status)
  end

  def empty_draft_without_operations?
    status == "draft" && stops.empty? && name.blank? && published_at.nil? && started_at.nil? && completed_at.nil? &&
      !route_reconciliation && route_load_movements.empty? && water_payments.empty? && incidents.empty? &&
      sync_operations.empty? && delivery_route_events.all? { |event| event.kind == "created" }
  end

  def publication_errors
    problems = []
    problems << "Asigná un repartidor" if driver.blank? || !driver.active?
    problems << "El repartidor no trabaja esta jornada" if driver && !driver.works_on?(scheduled_date)
    problems << "El repartidor está ausente" if driver && company.driver_absences.covering_date(scheduled_date).where(driver_id: driver.id).exists?
    operational_stops = stops.reject { |stop| stop.status == "skipped" }
    problems << "Agregá al menos una parada" if operational_stops.empty?
    problems << "Revisá ubicaciones sin confirmar" if !company.water_delivery? && operational_stops.any? { |stop| stop.customer.location_status != "confirmed" || !stop.customer.located? }
    problems << "Corregí paradas de otra fecha" if operational_stops.any? { |stop| stop.scheduled_date != scheduled_date }
    conflicts = company.delivery_routes.for_date(scheduled_date).active.where.not(id: id)
    problems << "El repartidor ya tiene otro recorrido" if driver_id.present? && conflicts.where(driver_id: driver_id).exists?
    problems
  end

  def recalculate_estimates!
    Routing::RouteEstimator.new(self).call
  end

  def make_available!
    company.with_lock("FOR NO KEY UPDATE") do
      reload
      return false unless status == "draft" && publication_errors.empty?

      update!(status: "published", published_at: Time.current)
      record_event!(kind: "published", description: "Recorrido disponible para #{driver.name}")
      true
    end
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
