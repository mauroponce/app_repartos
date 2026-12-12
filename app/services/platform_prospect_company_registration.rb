class PlatformProspectCompanyRegistration
  class AlreadyLinked < StandardError; end

  def initialize(prospect:, registration:, admin:, sale: nil)
    @prospect = prospect
    @registration = registration
    @admin = admin
    @sale = sale
  end

  def call!
    @prospect.with_lock do
      raise AlreadyLinked, "El prospecto ya está vinculado a una empresa." if @prospect.company_id
      @registration.save!
      @prospect.actor = @admin
      @prospect.update!(company: @registration.company)
      @prospect.activities.create!(platform_admin: @admin, kind: "conversion",
        description: "Empresa #{@registration.company.name} creada desde el prospecto", occurred_at: Time.current)
      if @sale
        PlatformProspectCommercial.new(@prospect, admin: @admin).confirm!(**@sale)
      end
    end
    @registration.company
  end
end
