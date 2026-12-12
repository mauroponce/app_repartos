module Platform
  class AgendaController < BaseController
    def index
      zone = ActiveSupport::TimeZone["America/Argentina/Buenos_Aires"]
      today = Time.current.in_time_zone(zone).to_date
      start_at = zone.local(today.year, today.month, today.day)
      scope = PlatformProspect.open.where(do_not_contact: false, unsubscribed_on: nil, archived: false)
      @sections = {
        "overdue" => [ "Seguimientos vencidos", scope.where("next_action_at < ?", start_at).order(:next_action_at, :id) ],
        "today" => [ "Para hoy", scope.where(next_action_at: start_at...start_at + 1.day).order(:next_action_at, :id) ],
        "upcoming" => [ "Próximos siete días", scope.where(next_action_at: (start_at + 1.day)...(start_at + 8.days)).order(:next_action_at, :id) ],
        "demos" => [ "Demostraciones agendadas", scope.where(status: "demo_scheduled").where.not(demo_on: nil).order(:demo_on, :id) ],
        "pilots" => [ "Pilotos para revisar", scope.where(status: "pilot").order(:pilot_started_on, :id) ],
        "without_action" => [ "Abiertos sin próxima acción", scope.where(next_action_at: nil).order(:updated_at, :id) ]
      }
      @selected_section = params[:section] if @sections.key?(params[:section])
      @page = [ params[:page].to_i, 1 ].max
      @counts = @sections.transform_values { |_label, relation| relation.count }
      @rows = @sections.transform_values.with_index do |(_label, relation), index|
        key = @sections.keys[index]
        relation.limit(30).offset(key == @selected_section ? (@page - 1) * 30 : 0).to_a
      end
    end
  end
end
