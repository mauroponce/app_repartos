module Admin
  class IntelligentReportsController < BaseController
    def index
      @kind = %w[daily weekly monthly].include?(params[:kind]) ? params[:kind] : "weekly"
      today = Time.current.in_time_zone(current_company.time_zone).to_date
      @start = begin
        date = Date.iso8601(params[:date].to_s)
        raise ArgumentError if date > today || date < today - 2.years

        period_start(date)
      rescue ArgumentError
        period_start(today)
      end
      ending = case @kind
      when "weekly" then @start.end_of_week(:monday)
      when "monthly" then @start.end_of_month
      else @start
      end
      @finish = ending
      @section = params[:section].presence_in(%w[summary clients routes]) || "summary"
      if params[:detail].present?
        source = IntelligentReports::Source.new(company: current_company, from: @start, to: ending)
        @details = IntelligentReports::Details.new(source: source, key: params[:detail], page: params[:page],
          driver_id: params[:driver_id].presence&.to_i, driver_filter: params.key?(:driver_id)).call
        return render :detail, layout: turbo_frame_request? ? false : "admin"
      end
      @report = current_company.intelligent_reports.find_or_create_by!(period_kind: @kind, period_start: @start) { |report| report.period_end = ending }
      @report.refresh!
      @data = @report.snapshot.deep_symbolize_keys
      respond_to do |format|
        format.html
        format.csv do
          source = IntelligentReports::Source.new(company: current_company, from: @start, to: ending)
          send_data "\uFEFF" + IntelligentReports::Export.new(source: source, data: @data).call,
            filename: "rutahoy-analizar-#{@start}-#{ending}.csv", type: "text/csv; charset=utf-8"
        end
      end
    end

    private

    def period_start(date)
      case @kind
      when "weekly" then date.beginning_of_week(:monday)
      when "monthly" then date.beginning_of_month
      else date
      end
    end
  end
end
