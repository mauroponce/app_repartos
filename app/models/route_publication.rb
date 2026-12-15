class RoutePublication < ApplicationRecord
  include TenantIntegrity
  belongs_to :delivery_run
  belongs_to :requested_by, class_name: "User"
  belongs_to :proposal, class_name: "RouteOptimizationProposal", optional: true
  validates :state, inclusion: { in: %w[pending ready failed manual] }
  validate -> { %i[delivery_run requested_by proposal].each { |name| same_company(name) } }
  validate do
    errors.add(:proposal, "debe pertenecer a la hoja") if proposal && proposal.delivery_run_id != delivery_run_id
  end
  after_commit :notify_change

  def blocked?
    state.in?(%w[pending failed])
  end

  def stalled?
    state == "pending" && (proposal ? proposal.expires_at <= Time.current : updated_at < 10.minutes.ago)
  end

  def use_manual!
    if proposal&.status.in?(%w[queued processing ready])
      proposal.update!(status: "discarded", error_message: "Se eligió conservar el orden manual.")
    end
    update!(state: "manual", error_message: nil)
  end

  def self.request!(user:, run:, settings: {}, review_key: nil)
    publication = nil
    enqueue = false
    user.company.with_lock do
      user.reload
      raise ArgumentError, "Requiere administración o supervisión" unless user.active? && user.manages_customers? && run.company_id == user.company_id
      run = user.company.delivery_runs.find(run.id)
      run.lock!
      raise ArgumentError, "La hoja ya tiene ejecución o está finalizada" unless run.editable?
      raise ArgumentError, "Asigná un repartidor activo antes de confirmar" unless run.driver&.active?
      stops = run.visits.reorder(:id)
      user.company.customers.where(id: stops.select(:customer_id)).order(:id).lock.load
      user.company.delivery_schedules.where(id: stops.select(:delivery_schedule_id)).order(:id).lock.load
      stops.lock.load
      orders = user.company.delivery_orders.where(visit_id: stops.select(:id)).order(:id).lock.to_a
      if review_key && review_key != self.review_key(run)
        raise ArgumentError, "La hoja cambió desde la revisión; volvé a revisarla antes de publicar"
      end
      problem = RouteOptimization::Problem.new(run, settings: settings)
      PlanningRules.assert_existing_run!(run: run, orders: orders, departure: problem.settings.fetch("departure"))
      publication = find_or_initialize_by(company: user.company, delivery_run: run)
      key = problem.calculation_key
      unless publication.persisted? && publication.input_key == key && publication.state.in?(%w[pending ready]) && !publication.stalled?
        publication.assign_attributes(requested_by: user, settings: settings, input_key: key, state: "pending", proposal: nil, error_message: nil)
        publication.updated_at = Time.current
        publication.save!
        run.update_columns(assignment_version: run.assignment_version + 1)
      end
      enqueue = publication.state == "pending"
    end
    PrepareRoutePublicationJob.perform_later(user.company_id, run.id) if enqueue
    publication
  end

  def self.review_key(run)
    visits = run.visits.reorder(:id).to_a
    orders = run.company.delivery_orders.where(visit_id: visits.map(&:id)).order(:id).to_a
    customers = run.company.customers.where(id: visits.map(&:customer_id)).order(:id).to_a
    snapshot = [ run.attributes, visits.map(&:attributes), orders.map(&:attributes), customers.map { |customer| customer.attributes.slice("id", "address", "city", "latitude", "longitude", "location_verification") },
      run.company.attributes.slice("time_zone", "routing_departure", "routing_workday_minutes", "depot_latitude", "depot_longitude") ]
    Digest::SHA256.hexdigest(JSON.generate(snapshot))
  end

  def self.use_manual!(user:, run:, review_key: nil, expected_revision: nil)
    user.company.with_lock do
      user.reload
      raise ArgumentError, "No tenés permiso para publicar la hoja" unless user.active? && user.manages_customers? && run.company_id == user.company_id
      run = user.company.delivery_runs.find(run.id)
      run.lock!
      raise ArgumentError, "La hoja cambió desde la revisión; volvé a revisarla antes de publicar" if expected_revision && run.updated_at.iso8601(6) != expected_revision
      raise ArgumentError, "La hoja ya tiene ejecución o está finalizada" unless run.editable?
      raise ArgumentError, "Asigná un repartidor activo antes de publicar" unless run.driver&.active?
      user.company.customers.where(id: run.visits.select(:customer_id)).order(:id).lock.load
      run.visits.reorder(:id).lock.load
      orders = user.company.delivery_orders.where(visit_id: run.visits.select(:id)).lock.to_a
      raise ArgumentError, "La hoja no tiene paradas para publicar" if run.draft? && run.visits.empty?
      unless orders.all? { |order| order.pending? && order.scheduled_date == run.scheduled_date && order.visit&.delivery_run_id == run.id }
        raise ArgumentError, "Las entregas cambiaron; revisá la hoja antes de publicar"
      end
      if review_key && review_key != self.review_key(run)
        raise ArgumentError, "La hoja cambió desde la revisión; volvé a revisarla antes de publicar"
      end
      PlanningRules.assert_existing_run!(run: run, orders: orders)
      publication = find_or_initialize_by(company: user.company, delivery_run: run)
      publication.use_manual! if publication.persisted?
      publication.update!(requested_by: user, state: "manual", input_key: self.review_key(run), error_message: nil)
      run.update!(status: :assigned) if run.draft?
    end
  end

  private

  def notify_change
    Turbo::StreamsChannel.broadcast_action_to(company, :operations, action: "operations_refresh")
  rescue StandardError => error
    Rails.logger.warn("Route publication notification unavailable: #{error.class.name}")
  end
end
