class OperationsDriverAssignment
  def self.call(user:, run_id:, driver_id:, assignment_version:, reason:)
    user.company.with_lock do
      user.reload
      raise ArgumentError, "No tenés permiso para cambiar repartidores" unless user.active? && user.manages_customers?
      company = user.company
      run = company.delivery_runs.lock.find(run_id)
      raise ArgumentError, "La hoja cambió; actualizá el centro de operaciones" unless run.assignment_version == Integer(assignment_version.to_s, 10)
      raise ArgumentError, "La hoja no admite cambiar repartidor" unless run.status.in?(%w[assigned in_progress])
      raise ArgumentError, "La publicación de la hoja está pendiente; resolvela antes de cambiar repartidor" if run.routing_blocked?
      driver = company.users.active.driver.find(driver_id)
      raise ArgumentError, "Elegí otro repartidor" if run.driver_id == driver.id
      reason = reason.to_s.strip
      raise ArgumentError, "Escribí un motivo de hasta 500 caracteres" if reason.blank? || reason.length > 500
      previous = run.driver
      run.driver = driver
      # VROOM's multivehicle snapshot contains the former driver's vehicle
      # capacity and name. The single-route OSRM publication is independent.
      run.optimization_data = {} if run.optimization_data["driver_id"].present?
      run.save!
      company.delivery_run_driver_changes.create!(delivery_run: run, user: user, from_driver: previous,
        to_driver: driver, assignment_version: run.assignment_version, reason: reason)
      run
    end
  end
end
