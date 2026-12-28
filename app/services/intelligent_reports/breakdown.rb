module IntelligentReports
  class Breakdown
    def initialize(source)
      @source, @company = source, source.company
    end

    def call
      { series: series, product_rows: products, drivers: drivers, containers: containers }
    end

    private

    def series
      sales = @company.water_delivery? ? @source.sales.joins(:stop).group("stops.scheduled_date").sum(:amount) : {}
      zone = ActiveRecord::Base.connection.quote(@company.time_zone)
      date_sql = Arel.sql("DATE(received_at AT TIME ZONE 'UTC' AT TIME ZONE #{zone})")
      collections = if @company.water_delivery?
        @source.confirmed_payments.group(date_sql).sum(:amount)
      else
        @source.closed.group(:scheduled_date).sum(:collected_amount)
      end
      today = Time.current.in_time_zone(@company.time_zone).to_date
      (@source.from..[ @source.to, today ].min).map do |date|
        { date: date.iso8601, sales: (@company.water_delivery? ? sales.fetch(date, 0) : nil), collections: collections.fetch(date, 0) }
      end
    end

    def products
      return [] unless @company.water_delivery?

      @source.lines.group(:product_id, :product_name, :sale_unit)
        .pluck(:product_id, :product_name, :sale_unit, Arel.sql("SUM(delivered_quantity)"),
          Arel.sql("SUM(delivered_quantity * unit_price)"), Arel.sql("COUNT(*) FILTER (WHERE unit_price IS NULL)"))
        .map { |id, name, unit, quantity, amount, unknown| { id: id, name: name, unit: unit, quantity: quantity, amount: (unknown.zero? ? amount : nil) } }
        .sort_by { |row| [ -row[:quantity], row[:name] ] }
    end

    def drivers
      grouped = @source.planned.left_joins(:delivery_route).group("delivery_routes.driver_id", :status).count
      sales = @company.water_delivery? ? @source.sales.joins(:stop)
        .joins("LEFT JOIN delivery_routes ON delivery_routes.id = stops.delivery_route_id")
        .group("delivery_routes.driver_id").sum(:amount) : {}
      collections = if @company.water_delivery?
        @source.confirmed_payments.left_joins(:delivery_route).group("delivery_routes.driver_id").sum(:amount)
      else
        @source.closed.left_joins(:delivery_route).group("delivery_routes.driver_id").sum(:collected_amount)
      end
      repasses = @source.planned.where(status: "pending").where.not(postponed_at: nil)
        .left_joins(:delivery_route).group("delivery_routes.driver_id").count
      ids = (grouped.keys.map(&:first) | sales.keys | collections.keys)
      names = @company.users.where(id: ids.compact).pluck(:id, :name).to_h
      ids.map do |id|
        counts = grouped.filter_map { |(driver_id, status), count| [ status, count ] if driver_id == id }.to_h
        { id: id, name: names.fetch(id, "Administración / sin ruta"), visits: counts.values.sum,
          closed: counts.except("pending").values.sum, pending: counts.fetch("pending", 0),
          no_purchase: counts.fetch("no_purchase", 0), failed: counts.fetch("not_delivered", 0) + counts.fetch("rescheduled", 0),
          repasses: repasses.fetch(id, 0), sales: (@company.water_delivery? ? sales.fetch(id, 0) : nil), collections: collections.fetch(id, 0) }
      end.sort_by { |row| row[:name].downcase }
    end

    def containers
      return [] unless @company.water_delivery?

      returned = Hash.new(0)
      visit_returns = Water::VisitReturns.new(@company)
      @source.closed.includes(:sync_operations, :water_closure_corrections).find_each do |stop|
        visit_returns.for_stop(stop).each { |id, quantity| returned[id] += quantity }
      end
      quantities = @source.lines.where.not(returnable_container_type_id: nil).group(:returnable_container_type_id)
        .pluck(:returnable_container_type_id, Arel.sql("SUM(delivered_quantity * containers_per_unit)"),
          Arel.sql("COUNT(*) FILTER (WHERE NOT container_snapshot_known OR containers_per_unit IS NULL)"))
        .to_h { |id, amount, unknown| [ id, unknown.zero? ? amount : nil ] }
      names = @company.returnable_container_types.where(id: returned.keys | quantities.keys).pluck(:id, :name).to_h
      returned.each_key { |id| names[id] = visit_returns.name_for(id) if id.negative? }
      names.map do |id, name|
        delivered = quantities.fetch(id, 0)
        { name: name, delivered: delivered, returned: returned.fetch(id, 0), net: (delivered - returned.fetch(id, 0) if delivered) }
      end
    end
  end
end
