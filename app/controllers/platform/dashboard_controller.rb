module Platform
  class DashboardController < BaseController
    def index
      @days = [ 7, 30, 90 ].include?(params[:days].to_i) ? params[:days].to_i : 30
      @current = PlatformProspect.group(:status).count
      @total = PlatformProspect.count
      pipeline = PlatformProspect.open.where(archived: false)
      @uncontacted = pipeline.where(last_contact_at: nil, first_contact_on: nil).count
      @qualified = pipeline.where("score >= 60 AND known_criteria >= 4").count
      zone = ActiveSupport::TimeZone["America/Argentina/Buenos_Aires"]
      today = Time.current.in_time_zone(zone).to_date
      start_at = zone.local(today.year, today.month, today.day)
      open_scope = PlatformProspect.open.where(do_not_contact: false, unsubscribed_on: nil, archived: false)
      @overdue = open_scope.where("next_action_at < ?", start_at).count
      @today = open_scope.where(next_action_at: start_at...start_at + 1.day).count
      @events = PlatformProspectActivity.where(occurred_at: @days.days.ago..Time.current).group(:kind).count
      @status_events = PlatformProspectActivity.where(kind: "status_change", occurred_at: @days.days.ago..Time.current).group(:to_status).count
      @responses = @events.fetch("email_received", 0)
      @created = PlatformProspect.where(created_at: @days.days.ago..Time.current).count
      @demos_scheduled = pipeline.where(status: "demo_scheduled").where.not(demo_on: nil).count
      @pilots = pipeline.where(status: "pilot").count
      @proposals_count = pipeline.where(status: "proposal").count
      @proposals = pipeline.where(status: "proposal", currency: PlatformProspect::CURRENCIES)
        .where.not(proposed_monthly_price: nil).group(:currency).sum(:proposed_monthly_price)
      @active_customers = PlatformProspect.active_contracts(today).count
      @cancelled_customers = PlatformProspect.where(confirmed_sale: true).where.not(company_id: nil)
        .where("cancelled_on <= ?", today).count
      @mrr = PlatformProspect.active_contracts(today).group(:contracted_currency).sum(:contracted_monthly_price)
      cohort = PlatformProspect.where(created_at: @days.days.ago..Time.current)
      @cohort_total = cohort.count
      @cohort_won = cohort.where(confirmed_sale: true).where.not(company_id: nil).count
    end
  end
end
