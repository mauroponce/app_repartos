class Incident < ApplicationRecord
  include TenantScoped

  STATUSES = %w[open in_progress resolved dismissed].freeze
  STATUS_LABELS = {
    "open" => "Pendiente",
    "in_progress" => "En gestión",
    "resolved" => "Resuelta",
    "dismissed" => "Descartada"
  }.freeze

  OUTCOMES = %w[not_delivered partial pending_visit route_issue].freeze
  OUTCOME_LABELS = {
    "not_delivered" => "No realizada",
    "partial" => "Entrega parcial",
    "pending_visit" => "Pendiente de visita",
    "route_issue" => "En ruta"
  }.freeze

  REPORTED_BY_ROLES = %w[super_admin admin driver].freeze
  REPORTED_BY_ROLE_LABELS = {
    "super_admin" => "Administración",
    "admin" => "Administración",
    "driver" => "Repartidor"
  }.freeze

  belongs_to :delivery_route
  belongs_to :stop, optional: true
  belongs_to :rescheduled_stop, class_name: "Stop", optional: true
  belongs_to :incident_cause, optional: true
  belongs_to :reported_by, class_name: "User", optional: true
  belongs_to :driver, class_name: "User", optional: true
  belongs_to :vehicle, optional: true

  has_many :incident_events, -> { order(occurred_at: :desc, id: :desc) }, dependent: :destroy
  has_one_attached :photo

  validates :reported_by_name, :driver_name, :cause_name, :scheduled_date, :reported_at, presence: true
  validates :category, inclusion: { in: IncidentCause::CATEGORIES }
  validates :outcome, inclusion: { in: OUTCOMES }
  validates :status, inclusion: { in: STATUSES }
  validates :reported_by_role, inclusion: { in: REPORTED_BY_ROLES }
  validates :delivered_packages_count, :pending_packages_count,
            numericality: { only_integer: true, greater_than_or_equal_to: 0 }, allow_nil: true
  validates :latitude, numericality: { in: -90..90 }, allow_nil: true
  validates :longitude, numericality: { in: -180..180 }, allow_nil: true
  validate :validate_tenant_associations
  validate :validate_coordinates_pair
  validate :validate_photo_attachment

  scope :active_cases, -> { where(incidents: { status: %w[open in_progress] }) }
  scope :prioritized, -> {
    order(
      Arel.sql(
        "CASE " \
        "WHEN incidents.status IN ('open', 'in_progress') AND incidents.urgent = TRUE THEN 0 " \
        "WHEN incidents.status = 'open' THEN 1 " \
        "WHEN incidents.status = 'in_progress' THEN 2 " \
        "ELSE 3 END ASC"
      ),
      Arel.sql("incidents.reported_at DESC, incidents.id DESC")
    )
  }

  def active_case?
    %w[open in_progress].include?(status)
  end

  def status_label
    STATUS_LABELS[status] || status
  end

  def outcome_label
    OUTCOME_LABELS[outcome] || outcome
  end

  def reported_by_role_label
    REPORTED_BY_ROLE_LABELS[reported_by_role] || "Administración"
  end

  def driver_initials
    driver_name.to_s.strip.split(/\s+/).first(2).map { |part| part[0] }.join.upcase.presence || "SR"
  end

  def subject_label
    stop&.customer&.name || vehicle_label.presence || delivery_route&.display_name || "Ruta de #{driver_name}"
  end

  def can_reschedule?
    active_case? && stop_id.present? && %w[not_delivered partial].include?(outcome) && rescheduled_stop_id.nil?
  end

  def gps_coordinates?
    latitude.present? && longitude.present?
  end

  def display_coordinates
    return [ latitude.to_f, longitude.to_f ] if gps_coordinates?
    stop&.customer&.coordinates
  end

  private

  def validate_tenant_associations
    if delivery_route.present? && delivery_route.company_id != company_id
      errors.add(:delivery_route, "debe pertenecer a la misma empresa")
    end
    if stop.present? && stop.company_id != company_id
      errors.add(:stop, "debe pertenecer a la misma empresa")
    end
    if stop.present? && delivery_route.present? && stop.delivery_route_id != delivery_route_id
      errors.add(:stop, "debe pertenecer a la ruta seleccionada")
    end
    if rescheduled_stop.present? && (rescheduled_stop.company_id != company_id || (stop && rescheduled_stop.customer_id != stop.customer_id))
      errors.add(:rescheduled_stop, "debe pertenecer a la empresa y al cliente de la visita")
    end
    if incident_cause.present? && incident_cause.company_id != company_id
      errors.add(:incident_cause, "debe pertenecer a la misma empresa")
    end
  end

  def validate_coordinates_pair
    if latitude.present? ^ longitude.present?
      errors.add(:latitude, "y longitud deben indicarse juntas")
    end
  end

  def validate_photo_attachment
    return unless photo.attached?

    unless photo.blob.content_type.to_s.start_with?("image/")
      errors.add(:photo, "debe ser una imagen válida")
    end
    if photo.blob.byte_size > 12.megabytes
      errors.add(:photo, "no puede superar los 12 MB")
    end
  end
end
