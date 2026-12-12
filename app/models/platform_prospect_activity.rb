class PlatformProspectActivity < ApplicationRecord
  KINDS = %w[note call email_sent email_received whatsapp meeting demo follow_up status_change pilot proposal conversion unsubscribe sale_confirmed price_correction sale_cancelled sale_reactivated].freeze
  CONTACT_KINDS = %w[call email_sent email_received whatsapp meeting demo].freeze
  KIND_LABELS = %w[Nota Llamada Email\ enviado Email\ recibido WhatsApp Reunión Demostración Seguimiento Cambio\ de\ estado Inicio\ de\ piloto Propuesta Conversión Baja Venta Corrección\ de\ precio Cancelación Reactivación].freeze

  belongs_to :platform_prospect
  belongs_to :platform_admin
  before_validation { self.occurred_at ||= Time.current }
  after_create :update_prospect_dates
  validates :kind, inclusion: { in: KINDS }
  validates :description, presence: true
  validates :occurred_at, presence: true

  def kind_label = KIND_LABELS[KINDS.index(kind)] || kind

  private

  def update_prospect_dates
    updates = { last_interaction_at: [ platform_prospect.last_interaction_at, occurred_at ].compact.max }
    if CONTACT_KINDS.include?(kind)
      updates[:last_contact_at] = [ platform_prospect.last_contact_at, occurred_at ].compact.max
      updates[:first_contact_on] = [ platform_prospect.first_contact_on, occurred_at.in_time_zone("America/Argentina/Buenos_Aires").to_date ].compact.min
    end
    platform_prospect.update_columns(updates)
  end
end
