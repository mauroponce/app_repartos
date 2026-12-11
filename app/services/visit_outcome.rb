# A visit result and an order fulfillment are separate facts. A completed
# weekly visit may have no merchandise and is still a successful visit.
class VisitOutcome
  def self.call(visit, orders: visit.delivery_orders.to_a)
    return nil if visit.pending?
    return visit.status unless visit.completed?

    if orders.empty?
      items = visit.delivery_items.to_a
      return "no_merchandise" if items.empty?
      return "attention" if items.any? { |item| item.delivered_quantity.nil? }
      return "partial" if items.any? { |item| item.delivered_quantity < item.planned_quantity }
      return "full"
    end

    results = orders.map(&:fulfillment_result)
    return "no_merchandise" if orders.all?(&:visit_kind?) && visit.completed?
    return "partial" if results.include?("partial")
    return "attention" if results.any? { |result| result.in?(%w[none unknown unrecorded]) }
    return "full" if orders.all?(&:fully_delivered?)
    "attention"
  end
end
