require "digest"

module Imports
  # La referencia firmada vincula los datos y la revisión con la empresa y el operador.
  class ApproveWaterWorkbookV2
    Result = Data.define(:preview, :reference)

    def initialize(company:, parsed:, actor:, reference_date: Date.current)
      @company, @parsed, @actor, @reference_date = company, parsed, actor, reference_date
    end

    def call
      self.class.authorize!(@company, @actor)
      preview = ReviewWaterWorkbookV2.new(company: @company, parsed: @parsed, reference_date: @reference_date).call
      raise ArgumentError, "La revisión tiene errores; corregí el archivo antes de aprobarlo." unless preview.valid?

      payload = { company_id: @company.id, actor_id: @actor.id, reference_date: @reference_date.iso8601,
        content_digest: self.class.digest(@parsed.to_h), review_digest: self.class.digest(preview.rows) }
      Result.new(preview: preview, reference: Rails.application.message_verifier(:water_workbook_v2_review).generate(payload))
    end

    def self.digest(value)
      Digest::SHA256.hexdigest(ActiveSupport::JSON.encode(value))
    end

    def self.authorize!(company, actor)
      allowed = actor&.persisted? && actor.active? && (actor.super_admin? || (actor.admin? && actor.company_id == company&.id))
      raise ArgumentError, "Sólo administración activa autorizada puede confirmar la importación." unless allowed && company&.persisted? && company.water_delivery?
    end
  end
end
