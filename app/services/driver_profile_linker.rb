class DriverProfileLinker
  def self.call(actor:, driver_id:, profile_id:, revision:)
    company = actor.company
    company.with_lock do
      actor.reload
      raise ArgumentError, "No tenés permiso para vincular perfiles" unless actor.active? && actor.manages_customers?

      driver = company.users.active.driver.find(driver_id)
      profile = company.driver_profiles.lock.find(profile_id)
      raise ArgumentError, "El perfil de la planilla está inactivo" unless profile.active?
      raise ArgumentError, "El perfil cambió en otra sesión; revisalo antes de confirmar" unless profile.updated_at.iso8601(6) == revision.to_s
      raise ArgumentError, "El perfil ya está vinculado; actualizá la ficha" if profile.user_id.present?
      raise ArgumentError, "Este repartidor ya tiene otro perfil vinculado" if company.driver_profiles.where(user_id: driver.id).exists?

      profile.update!(user: driver)
      company.driver_profile_link_events.create!(driver_profile: profile, user: driver, actor: actor)
      profile
    end
  end
end
