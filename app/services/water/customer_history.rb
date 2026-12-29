module Water
  class CustomerHistory
    PAGE_SIZE = 25
    FILTERS = %w[all visits payments other].freeze
    Event = Data.define(:kind, :record, :date)

    attr_reader :events, :page, :has_more, :filter

    def initialize(customer:, filter:, page:)
      @customer = customer
      @filter = filter.presence_in(FILTERS) || "all"
      @page = [ page.to_i, 1 ].max
    end

    def call
      # Rails persiste los datetime como timestamp sin zona en UTC.
      local_day = ->(column) { "((#{column} AT TIME ZONE 'UTC') AT TIME ZONE :time_zone)::date" }
      clauses = []
      clauses << "SELECT 'visit' AS kind, id, scheduled_date AS day, COALESCE(completed_at, scheduled_date::timestamp) AS ordered_at FROM stops WHERE company_id = :company_id AND customer_id = :customer_id" if %w[all visits].include?(filter)
      repass_time = "COALESCE(sync_operations.client_recorded_at, sync_operations.processed_at, sync_operations.created_at)"
      clauses << "SELECT 'repass' AS kind, sync_operations.id, #{local_day.call(repass_time)} AS day, #{repass_time} AS ordered_at FROM sync_operations INNER JOIN stops ON stops.id = sync_operations.stop_id AND stops.company_id = sync_operations.company_id WHERE sync_operations.company_id = :company_id AND stops.customer_id = :customer_id AND sync_operations.action = 'postpone_stop' AND sync_operations.status = 'applied'" if %w[all visits].include?(filter)
      clauses << "SELECT 'payment' AS kind, id, #{local_day.call('received_at')} AS day, received_at AS ordered_at FROM water_payments WHERE company_id = :company_id AND customer_id = :customer_id" if %w[all payments].include?(filter)
      if %w[all other].include?(filter)
        clauses << "SELECT 'entry' AS kind, id, #{local_day.call('created_at')} AS day, created_at AS ordered_at FROM water_account_entries WHERE company_id = :company_id AND customer_id = :customer_id AND kind NOT IN ('sale', 'payment')"
        clauses << "SELECT 'container' AS kind, id, #{local_day.call('created_at')} AS day, created_at AS ordered_at FROM water_container_movements WHERE company_id = :company_id AND customer_id = :customer_id AND stop_id IS NULL"
        clauses << "SELECT 'incident' AS kind, incidents.id, #{local_day.call('reported_at')} AS day, reported_at AS ordered_at FROM incidents INNER JOIN stops ON stops.id = incidents.stop_id AND stops.company_id = incidents.company_id WHERE incidents.company_id = :company_id AND stops.customer_id = :customer_id"
      end
      sql = "SELECT kind, id, day FROM (#{clauses.join(' UNION ALL ')}) events ORDER BY day DESC, ordered_at DESC, id DESC, kind DESC LIMIT :limit OFFSET :offset"
      sql = ActiveRecord::Base.sanitize_sql_array([ sql, { company_id: @customer.company_id, customer_id: @customer.id,
        time_zone: @customer.company.time_zone, limit: PAGE_SIZE + 1, offset: (@page - 1) * PAGE_SIZE } ])
      rows = ActiveRecord::Base.connection.select_all(sql).to_a
      @has_more = rows.size > PAGE_SIZE
      rows = rows.first(PAGE_SIZE)
      ids = rows.group_by { |row| row["kind"] }.transform_values { |items| items.map { |item| item["id"] } }
      records = {
        "visit" => @customer.stops.where(id: ids.fetch("visit", [])).includes(:closed_by, :stop_product_lines, :water_account_entries, :water_payments, :sync_operations, delivery_route: :driver, water_container_movements: :returnable_container_type).index_by(&:id),
        "repass" => SyncOperation.where(company_id: @customer.company_id, id: ids.fetch("repass", [])).includes(:user).index_by(&:id),
        "payment" => @customer.water_payments.where(id: ids.fetch("payment", [])).includes(:actor, :reviewed_by, :delivery_route, receipt_attachment: :blob).index_by(&:id),
        "entry" => @customer.water_account_entries.where(id: ids.fetch("entry", [])).includes(:actor).index_by(&:id),
        "container" => @customer.water_container_movements.where(id: ids.fetch("container", [])).includes(:actor, :returnable_container_type).index_by(&:id),
        "incident" => Incident.where(company_id: @customer.company_id, id: ids.fetch("incident", [])).index_by(&:id)
      }
      @events = rows.filter_map do |row|
        record = records.fetch(row["kind"])[row["id"].to_i]
        Event.new(kind: row["kind"], record: record, date: row["day"].to_date) if record
      end
      self
    end
  end
end
