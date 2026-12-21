class OperationalCheckJob < ApplicationJob
  def perform(token)
    Rails.logger.info("Verificación de Solid Queue completada: #{token}")
  end
end
