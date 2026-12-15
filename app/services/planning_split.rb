# Creates a set of draft runs as one operation. The same generation keys make
# retries safe after a lost HTTP response; no sheet is published here.
class PlanningSplit
  def self.call(user:, date:, segments:, attributes:, repeat_weekly: false)
    company = user.company
    rows = Array(segments).map(&:to_h)
    raise ArgumentError, "La división necesita entre 2 y 10 vueltas" unless rows.size.between?(2, 10)
    keys = rows.map { |row| row["generation_key"] || row[:generation_key] }
    raise ArgumentError, "Cada vuelta necesita una clave única" unless keys.uniq.size == rows.size
    ids = rows.flat_map { |row| Array(row["order_ids"] || row[:order_ids]).map(&:to_s) }
    raise ArgumentError, "Cada pedido debe aparecer una sola vez" unless ids.uniq.size == ids.size
    raise ArgumentError, "Elegí el depósito para recargar entre vueltas" unless company.depot_latitude && company.depot_longitude

    company.with_lock do
      rows.map do |row|
        values = attributes.to_h.symbolize_keys.merge(name: "", planning_departure: row["departure"] || row[:departure],
          routing_origin: "company", routing_return_to_depot: true)
        PlanningPreparation.call(user: user, date: date, run_id: nil, revision: nil,
          generation_key: row["generation_key"] || row[:generation_key],
          order_ids: row["order_ids"] || row[:order_ids], attributes: values,
          repeat_weekly: repeat_weekly)
      end
    end
  end
end
