module Platform
  class AgendaController < BaseController
    def index
      zone = ActiveSupport::TimeZone["America/Argentina/Buenos_Aires"]
      today = Time.current.in_time_zone(zone).to_date
      start_at = zone.local(today.year, today.month, today.day)
      scope = PlatformProspect.open.where(do_not_contact: false, unsubscribed_on: nil, archived: false)
      @overdue = scope.where("next_action_at < ?", start_at).order(:next_action_at).limit(100)
      @today = scope.where(next_action_at: start_at...start_at + 1.day).order(:next_action_at).limit(100)
      @upcoming = scope.where(next_action_at: (start_at + 1.day)...(start_at + 8.days)).order(:next_action_at).limit(100)
      @demos = scope.where(status: "demo_scheduled").where.not(demo_on: nil).order(:demo_on).limit(100)
      @pilots = scope.where(status: "pilot").order(:pilot_started_on).limit(100)
      @without_action = scope.where(next_action_at: nil).order(:updated_at).limit(100)
    end
  end
end
