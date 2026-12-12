module Platform
  class ProspectActivitiesController < BaseController
    def create
      prospect = PlatformProspect.find(params[:prospect_id])
      activity = prospect.activities.new(params.expect(activity: %i[kind description result occurred_at]))
      activity.platform_admin = Current.platform_session.platform_admin
      if activity.kind.in?(PlatformProspectActivity::KINDS - %w[status_change conversion]) && activity.valid? && activity.occurred_at <= 5.minutes.from_now
        prospect.with_lock do
          activity.save!
          updates = case activity.kind
          when "email_received" then { status: "replied" }
          when "demo" then { status: "demo_done", demo_on: activity.occurred_at.in_time_zone("America/Argentina/Buenos_Aires").to_date }
          when "pilot" then { status: "pilot", pilot_started_on: activity.occurred_at.in_time_zone("America/Argentina/Buenos_Aires").to_date }
          when "proposal" then { status: "proposal" }
          when "unsubscribe" then { do_not_contact: true, unsubscribed_on: activity.occurred_at.in_time_zone("America/Argentina/Buenos_Aires").to_date }
          else {}
          end
          if updates.any?
            prospect.actor = Current.platform_session.platform_admin
            prospect.update!(updates)
          end
        end
        redirect_to platform_prospect_path(prospect), notice: "Actividad registrada.", status: :see_other
      else
        redirect_to platform_prospect_path(prospect), alert: activity.errors.full_messages.to_sentence.presence || "Revisá el tipo y la fecha de la actividad.", status: :see_other
      end
    end
  end
end
