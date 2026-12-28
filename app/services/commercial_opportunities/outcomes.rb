module CommercialOpportunities
  class Outcomes
    def initialize(company:, dates: nil)
      @company, @dates = company, dates
    end

    def call
      opportunities = @company.commercial_opportunities
      orders = opportunities.where(result_action: "create_order")
      if @dates
        recorded_orders = @company.sync_operations.where(action: "create_order", status: "applied",
          stop_id: orders.select(:result_stop_id))
          .where("COALESCE(client_recorded_at, processed_at) >= ? AND COALESCE(client_recorded_at, processed_at) < ?",
            time_range.begin, time_range.end)
        orders = orders.where(result_stop_id: recorded_orders.select(:stop_id))
      end
      contacts = opportunities.where(status: "contacted")
      contacts = contacts.where(handled_at: time_range) if @dates

      sales = opportunities.where(status: "converted").where.not(result_stop_id: nil)
      sales = sales.joins(:result_stop).where(stops: { scheduled_date: @dates }) if @dates
      stop_ids = sales.select(:result_stop_id)
      amounts = @company.water_account_entries.where(stop_id: stop_ids, kind: %w[sale adjustment reversal])
        .group(:stop_id).sum(:amount).select { |_id, amount| amount.positive? }
      sold_stop_ids = @company.water_account_entries.where(stop_id: amounts.keys, kind: "sale").distinct.pluck(:stop_id)
      recovered = sales.where(kind: "lapsed", result_stop_id: sold_stop_ids).distinct.count(:customer_id)
      contacted_ids = contacts.pluck(:customer_id) | orders.pluck(:customer_id) | sales.pluck(:customer_id)
      @records = {
        contacts: @company.customers.where(id: contacted_ids),
        orders: @company.stops.where(id: orders.select(:result_stop_id)),
        sales: @company.stops.where(id: sold_stop_ids),
        recovered: @company.customers.where(id: sales.where(kind: "lapsed", result_stop_id: sold_stop_ids).select(:customer_id))
      }
      { contacts: contacted_ids.size, orders: orders.distinct.count(:result_stop_id), sales: sold_stop_ids.size,
        recovered: recovered, revenue: amounts.slice(*sold_stop_ids).values.sum }
    end

    def records(kind)
      call unless @records
      @records.fetch(kind)
    end

    private

    def time_range
      zone = Time.find_zone!(@company.time_zone)
      start_at = zone.local(@dates.begin.year, @dates.begin.month, @dates.begin.day)
      end_date = @dates.end + 1.day
      start_at...zone.local(end_date.year, end_date.month, end_date.day)
    end
  end
end
