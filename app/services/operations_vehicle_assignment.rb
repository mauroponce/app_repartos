class OperationsVehicleAssignment
  def self.call(user:, run_id:, vehicle_id:, vehicle_version:, reason:)
    user.company.with_lock do
      user.reload
      raise ArgumentError, "No tenés permiso para cambiar vehículos" unless user.active? && user.manages_customers?
      company = user.company
      run = company.delivery_runs.lock.find(run_id)
      raise ArgumentError, "La hoja cambió; actualizá el centro de operaciones" unless run.vehicle_version == Integer(vehicle_version.to_s, 10)
      raise ArgumentError, "La hoja no admite cambiar vehículo" unless run.status.in?(%w[assigned in_progress])
      vehicle = vehicle_id.present? ? company.vehicles.active.find(vehicle_id) : nil
      raise ArgumentError, "Elegí otro vehículo" if run.vehicle_id == vehicle&.id
      reason = reason.to_s.strip
      raise ArgumentError, "Escribí un motivo de hasta 500 caracteres" if reason.blank? || reason.length > 500
      previous = run.vehicle
      run.update!(vehicle: vehicle)
      company.delivery_run_vehicle_changes.create!(delivery_run: run, user: user, from_vehicle: previous,
        to_vehicle: vehicle, vehicle_version: run.vehicle_version, reason: reason)
      run
    end
  end
end
