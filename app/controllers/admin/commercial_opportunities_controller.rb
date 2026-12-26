module Admin
  class CommercialOpportunitiesController < BaseController
    before_action :require_water_profile!

    def index
      @kind = CommercialOpportunity::KINDS.include?(params[:kind]) ? params[:kind] : nil
      @status = CommercialOpportunity::STATUSES.include?(params[:status]) ? params[:status] : "pending"
      @query = params[:q].to_s.strip.first(100)
      @upcoming = params[:upcoming] == "1"
      scope = current_company.commercial_opportunities.includes(:customer, :product, :result_stop).where(status: @status)
      scope = scope.none if !current_company.commercial_suggestions_enabled? && @status.in?(%w[pending contacted])
      scope = scope.joins(:customer).where(customers: { active: true }) if @status.in?(%w[pending contacted])
      if @status.in?(%w[pending contacted])
        scope = scope.where("commercial_opportunities.product_id IS NULL OR commercial_opportunities.product_id IN (?)",
          current_company.products.where(active: true).select(:id))
      end
      scope = scope.where(kind: @kind) if @kind
      if @upcoming
        today = Time.current.in_time_zone(current_company.time_zone).to_date
        planned_customers = current_company.stops.where(status: "pending", scheduled_date: today..(today + 7.days)).select(:customer_id)
        scope = scope.where(customer_id: planned_customers)
      end
      scope = scope.joins(:customer).where("customers.name ILIKE :q OR customers.street ILIKE :q OR customers.phone ILIKE :q",
        q: "%#{Customer.sanitize_sql_like(@query)}%") if @query.present?
      @total = scope.count
      @page = [ params[:page].to_i, 1 ].max
      @opportunities = scope.order(generated_at: :desc, id: :desc).limit(30).offset((@page - 1) * 30)
      @counts = current_company.commercial_opportunities.group(:status).count
      @orders = current_company.commercial_opportunities.where(result_action: "create_order").count
      sales = current_company.commercial_opportunities.where(result_action: %w[create_order create_sale close_stop])
        .joins(result_stop: :stop_product_lines).where(stops: { status: %w[delivered partially_delivered no_purchase] }, stop_product_lines: { operational: true })
        .where("stop_product_lines.delivered_quantity > 0")
      @sales = sales.distinct.count(:id)
      @revenue = sales.sum("stop_product_lines.delivered_quantity * stop_product_lines.unit_price")
      @recovered = sales.where(kind: "lapsed").distinct.count("commercial_opportunities.customer_id")
      @conversion_rate = (@counts.fetch("converted", 0).to_f / [ @counts.fetch("converted", 0) + @counts.fetch("contacted", 0) + @counts.fetch("dismissed", 0), 1 ].max * 100).round
    end

    def update
      opportunity = current_company.commercial_opportunities.find(params[:id])
      unless %w[contacted dismissed].include?(params[:status]) && opportunity.status.in?(%w[pending contacted])
        return redirect_to admin_commercial_opportunities_path, alert: "La oportunidad ya fue atendida."
      end
      opportunity.update!(status: params[:status], handled_by: current_user, handled_at: Time.current)
      redirect_to admin_commercial_opportunities_path, notice: "Oportunidad actualizada."
    end
  end
end
