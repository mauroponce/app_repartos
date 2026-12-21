class DeliveryRouteEvent < ApplicationRecord
  include TenantScoped

  KINDS = %w[created published driver_changed vehicle_changed started incident_reported completed stop_corrected].freeze
  KIND_LABELS = {
    "created" => "Ruta creada",
    "published" => "Publicada",
    "driver_changed" => "Cambio de repartidor",
    "vehicle_changed" => "Cambio de vehículo",
    "started" => "Inicio de recorrido",
    "incident_reported" => "Incidencia registrada",
    "completed" => "Ruta finalizada",
    "stop_corrected" => "Corrección de entrega"
  }.freeze

  belongs_to :delivery_route
  belongs_to :actor, class_name: "User", optional: true
  belongs_to :driver, class_name: "User", optional: true

  validates :actor_name, :description, :occurred_at, presence: true
  validates :kind, inclusion: { in: KINDS }

  def kind_label
    KIND_LABELS[kind] || kind
  end
end
