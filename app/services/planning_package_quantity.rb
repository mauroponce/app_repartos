# Changes physical packages for one dated delivery without changing its
# merchandise or its recurring schedule. A saved turn is checked again before
# the transaction commits.
class PlanningPackageQuantity
  def self.call(user:, order_id:, revision:, package_count:)
    count = Integer(package_count.to_s, 10)
    raise ArgumentError, "Ingresá entre 1 y 999999 paquetes" unless count.between?(1, 999_999)

    company = user.company
    company.with_lock do
      user.reload
      raise ArgumentError, "No tenés permiso para cambiar paquetes" unless user.active? && user.manages_customers?

      order = company.delivery_orders.includes(visit: :delivery_run).find(order_id)
      raise ArgumentError, "La entrega ya no se puede editar" unless order.delivery_kind? && order.editable? && order.scheduled_date >= company.local_date
      raise ArgumentError, "La entrega cambió; actualizá antes de guardar" unless order.updated_at.iso8601(6) == revision.to_s

      run = order.visit&.delivery_run
      raise ArgumentError, "La hoja ya está publicada" if run&.published_for_follow_up?

      order.update!(package_count: count)
      if run
        orders = run.visits.includes(:delivery_orders).flat_map { |visit| visit.delivery_orders.to_a }
        PlanningRules.assert_existing_run!(run: run, orders: orders)
        if (publication = run.route_publication)&.blocked?
          proposal = publication.proposal
          proposal.update!(status: "discarded", error_message: "La carga cambió; se requiere una nueva confirmación.") if proposal&.status.in?(%w[queued processing ready])
          publication.update!(state: "failed", proposal: nil,
            error_message: "La carga cambió; revisá y confirmá la publicación nuevamente.")
        end
        run.touch
      end
      order
    end
  end
end
