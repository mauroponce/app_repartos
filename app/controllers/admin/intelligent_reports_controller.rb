module Admin
  class IntelligentReportsController < BaseController
    before_action :require_water_profile!

    def index
      @kind = params[:kind] == "weekly" ? "weekly" : "daily"
      today = Time.current.in_time_zone(current_company.time_zone).to_date
      @start = begin
        date = Date.iso8601(params[:date].to_s)
        raise ArgumentError if date > today || date < today - 2.years

        @kind == "weekly" ? date.beginning_of_week(:monday) : date
      rescue ArgumentError
        @kind == "weekly" ? (today - 1.week).beginning_of_week(:monday) : today - 1.day
      end
      ending = @kind == "weekly" ? @start + 6.days : @start
      @report = current_company.intelligent_reports.create_or_find_by!(period_kind: @kind, period_start: @start) { |report| report.period_end = ending }
      @report.refresh!
      @data = @report.snapshot.deep_symbolize_keys
    end
  end
end
