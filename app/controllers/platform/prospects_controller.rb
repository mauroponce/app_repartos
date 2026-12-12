require "csv"

module Platform
  class ProspectsController < BaseController
    before_action :set_prospect, only: %i[show edit update follow_up link_company confirm_sale correct_price cancel_sale reactivate_sale reopen]

    def index
      @prospects = filtered_scope.order(order_clause).limit(50).offset((page - 1) * 50)
      @page = page
      @industries = PlatformProspect.where.not(industry: [ nil, "" ]).distinct.order(:industry).pluck(:industry)
    end

    def export
      rows = filtered_scope.order(:id).limit(20_000)
      csv = CSV.generate(write_headers: true, headers: %w[ID Empresa Rubro Localidad Provincia Email Teléfono WhatsApp Web Vehículos Entregas Estado Score Prioridad Último_contacto Próxima_acción Fecha_próxima_acción No_contactar Fecha_baja Motivo_baja Autorización Fecha_autorización Fuente_autorización Canal_permitido Emails_rebotados Email_permitido WhatsApp_permitido Archivado]) do |output|
        rows.find_each do |prospect|
          output << csv_row(prospect)
        end
      end
      send_data "\uFEFF#{csv}", filename: "prospectos-#{Date.current}.csv", type: "text/csv; charset=utf-8"
    end

    def export_allowed
      channel = params[:channel].to_s
      unless channel.in?(%w[email whatsapp])
        return redirect_to platform_prospects_path, alert: "Elegí email o WhatsApp.", status: :see_other
      end
      scope = filtered_scope.where(archived: false, do_not_contact: false, contact_permission: %w[authorized requested])
      scope = channel == "email" ? scope.where.not(email: [ nil, "" ]) : scope.where.not(whatsapp: [ nil, "" ])
      csv = CSV.generate(write_headers: true, headers: %w[ID Empresa Email Teléfono WhatsApp Canal Fecha_autorización Fuente_autorización]) do |output|
        scope.find_each do |prospect|
          next unless prospect.contact_allowed?(channel)
          output << [ prospect.id, prospect.name, prospect.email, csv_phone(prospect.phone), csv_phone(prospect.whatsapp),
            channel, prospect.permission_on, prospect.permission_source ].map { |value| safe_csv(value) }
        end
      end
      send_data "\uFEFF#{csv}", filename: "contactos-habilitados-#{channel}-#{Date.current}.csv", type: "text/csv; charset=utf-8"
    end

    def show
      @activities = @prospect.activities.includes(:platform_admin).order(occurred_at: :desc, id: :desc).limit(100)
      @return_to = safe_return_path
    end

    def new
      @prospect = PlatformProspect.new
    end

    def create
      @prospect = PlatformProspect.new(prospect_params)
      @prospect.actor = current_admin
      if @prospect.save
        redirect_to platform_prospect_path(@prospect), notice: "Prospecto creado.", status: :see_other
      else
        render :new, status: :unprocessable_entity
      end
    rescue ActiveRecord::RecordNotUnique
      render_cuit_conflict(:new)
    end

    def edit
    end

    def update
      @prospect.actor = current_admin
      if @prospect.update(prospect_params)
        if @prospect.saved_change_to_do_not_contact?
          @prospect.activities.create!(platform_admin: current_admin, kind: @prospect.do_not_contact? ? "unsubscribe" : "note",
            description: @prospect.do_not_contact? ? "Restricción de contacto activada" : "Restricción de contacto levantada", occurred_at: Time.current)
        end
        redirect_to platform_prospect_path(@prospect, return_to: safe_return_path), notice: "Prospecto actualizado.", status: :see_other
      else
        render :edit, status: :unprocessable_entity
      end
    rescue ActiveRecord::RecordNotUnique
      render_cuit_conflict(:edit)
    end

    def follow_up
      @prospect.with_lock do
        operation = params[:operation].to_s
        case operation
        when "complete"
          if @prospect.next_action_at
            @prospect.activities.create!(platform_admin: current_admin, kind: "follow_up", description: @prospect.next_action.presence || "Seguimiento realizado", result: params[:result], occurred_at: Time.current)
            @prospect.update!(next_action: params[:next_action].presence, next_action_at: params[:next_action_at].presence)
          end
        when "tomorrow", "three_days", "seven_days", "custom"
          date = case operation
          when "tomorrow" then 1.day.from_now
          when "three_days" then 3.days.from_now
          when "seven_days" then 7.days.from_now
          else params[:next_action_at]
          end
          raise ArgumentError, "Elegí una fecha válida." if operation == "custom" && (date.blank? || Time.zone.parse(date).nil?)
          @prospect.update!(next_action: params[:next_action].presence || @prospect.next_action.presence || "Seguimiento", next_action_at: date)
        else
          raise ArgumentError, "Acción desconocida."
        end
      end
      redirect_to platform_prospect_path(@prospect), notice: "Seguimiento actualizado.", status: :see_other
    rescue ActiveRecord::RecordInvalid, ArgumentError
      redirect_to platform_prospect_path(@prospect), alert: "Revisá la fecha del seguimiento.", status: :see_other
    end

    def link_company
      company = Company.find(params[:company_id])
      @prospect.with_lock do
        raise ActiveRecord::RecordInvalid, @prospect if @prospect.company_id.present?
        @prospect.actor = current_admin
        @prospect.update!(company: company)
        @prospect.activities.create!(platform_admin: current_admin, kind: "conversion", occurred_at: Time.current,
          description: "Vinculada a #{company.name}")
        if params[:confirmed_sale] == "1"
          PlatformProspectCommercial.new(@prospect, admin: current_admin).confirm!(price: params[:contracted_monthly_price],
            currency: params[:contracted_currency], date: params[:contracted_on])
        end
      end
      redirect_to platform_prospect_path(@prospect), notice: "Empresa vinculada.", status: :see_other
    rescue ActiveRecord::RecordInvalid, ActiveRecord::RecordNotUnique, PlatformProspectCommercial::InvalidAction
      redirect_to platform_prospect_path(@prospect), alert: "El prospecto o la empresa ya está vinculada.", status: :see_other
    end

    def confirm_sale
      commercial.confirm!(price: params[:contracted_monthly_price], currency: params[:contracted_currency],
        date: params[:contracted_on], notes: params[:notes])
      redirect_to platform_prospect_path(@prospect), notice: "Contratación confirmada.", status: :see_other
    rescue ActiveRecord::RecordInvalid, PlatformProspectCommercial::InvalidAction => error
      redirect_to platform_prospect_path(@prospect), alert: error.message, status: :see_other
    end

    def correct_price
      commercial.correct_price!(price: params[:contracted_monthly_price], currency: params[:contracted_currency], notes: params[:notes])
      redirect_to platform_prospect_path(@prospect), notice: "Precio contratado corregido.", status: :see_other
    rescue ActiveRecord::RecordInvalid, PlatformProspectCommercial::InvalidAction => error
      redirect_to platform_prospect_path(@prospect), alert: error.message, status: :see_other
    end

    def cancel_sale
      raise PlatformProspectCommercial::InvalidAction, "Confirmá la cancelación." unless params[:confirm_cancel] == "1"
      commercial.cancel!(date: params[:cancelled_on], reason: params[:cancellation_reason])
      redirect_to platform_prospect_path(@prospect), notice: "Cancelación registrada.", status: :see_other
    rescue ActiveRecord::RecordInvalid, PlatformProspectCommercial::InvalidAction => error
      redirect_to platform_prospect_path(@prospect), alert: error.message, status: :see_other
    end

    def reactivate_sale
      commercial.reactivate!(notes: params[:notes])
      redirect_to platform_prospect_path(@prospect), notice: "Contratación reactivada.", status: :see_other
    rescue ActiveRecord::RecordInvalid, PlatformProspectCommercial::InvalidAction => error
      redirect_to platform_prospect_path(@prospect), alert: error.message, status: :see_other
    end

    def reopen
      @prospect.with_lock do
        raise PlatformProspectCommercial::InvalidAction, "Solo se reabren oportunidades perdidas o descartadas." unless @prospect.status.in?(%w[lost discarded])
        @prospect.actor = current_admin
        @prospect.commercial_change = :reopen
        @prospect.update!(status: "researching")
      end
      redirect_to platform_prospect_path(@prospect), notice: "Oportunidad reabierta.", status: :see_other
    rescue ActiveRecord::RecordInvalid, PlatformProspectCommercial::InvalidAction => error
      redirect_to platform_prospect_path(@prospect), alert: error.message, status: :see_other
    end

    private

    def set_prospect = @prospect = PlatformProspect.find(params[:id])
    def current_admin = Current.platform_session.platform_admin
    def commercial = PlatformProspectCommercial.new(@prospect, admin: current_admin)
    def page = [ params[:page].to_i, 1 ].max

    def safe_return_path
      value = params[:return_to].to_s
      value.start_with?("/plataforma/prospectos?", "/plataforma/prospectos#") ? value : platform_prospects_path
    end

    def prospect_params
      params.expect(platform_prospect: %i[name legal_name cuit website industry province locality address instagram linkedin contact_name contact_role email phone whatsapp preferred_channel vehicle_count fleet_type daily_deliveries admin_count driver_count uses_excel uses_whatsapp uses_paper current_software recurring_deliveries planning_minutes planning_method recurrence_frequency delivery_control_method operational_problems source source_url public_evidence verified_on verification_status priority status first_contact_on next_action next_action_at demo_on pilot_started_on proposed_monthly_price currency loss_reason notes declared_fleet_text public_email public_email_source public_email_verified_on contact_permission permission_on permission_source communication_preferences do_not_contact unsubscribed_on unsubscribe_reason bounced_emails archived interested_in_demo])
    end

    def filtered_scope
      scope = PlatformProspect.all
      if params[:q].present?
        q = "%#{PlatformProspect.sanitize_sql_like(params[:q].strip)}%"
        scope = scope.where("name ILIKE :q OR email ILIKE :q OR phone ILIKE :q OR website ILIKE :q", q: q)
      end
      %i[status priority industry locality province source].each do |field|
        scope = scope.where(field => params[field]) if params[field].present?
      end
      scope = scope.where(fleet_type: params[:fleet_type]) if params[:fleet_type].present?
      scope = scope.where("score >= ?", params[:score_min].to_i) if params[:score_min].present?
      scope = scope.where("score <= ?", params[:score_max].to_i) if params[:score_max].present?
      scope = scope.where.not(email: [ nil, "" ]) if params[:with_email] == "1"
      scope = scope.where.not(whatsapp: [ nil, "" ]) if params[:with_whatsapp] == "1"
      scope = scope.where(last_contact_at: nil, first_contact_on: nil) if params[:uncontacted] == "1"
      scope = scope.where(verified_on: nil) if params[:unverified] == "1"
      scope = scope.where(next_action_at: nil) if params[:without_next_action] == "1"
      scope = scope.where(do_not_contact: true) if params[:do_not_contact] == "1"
      scope = scope.where(archived: params[:archived] == "1")
      today = Time.current.in_time_zone("America/Argentina/Buenos_Aires").to_date
      scope = scope.where("next_action_at < ?", today.in_time_zone("America/Argentina/Buenos_Aires").beginning_of_day) if params[:overdue] == "1"
      scope = scope.where(next_action_at: today.in_time_zone("America/Argentina/Buenos_Aires").all_day) if params[:today] == "1"
      scope
    end

    def order_clause
      case params[:sort]
      when "score" then { score: :desc, id: :asc }
      when "name" then { name: :asc, id: :asc }
      when "last_interaction" then { last_interaction_at: :desc, id: :desc }
      when "next_action" then { next_action_at: :asc, id: :asc }
      else { created_at: :desc, id: :desc }
      end
    end

    def safe_csv(value)
      text = value.to_s
      text.match?(/\A[\s\u0000-\u001f]*[=+@-]/) ? "'#{text}" : text
    end

    def csv_phone(value)
      value.present? ? "'#{value}" : nil
    end

    def csv_row(prospect)
      [ prospect.id, prospect.name, prospect.industry, prospect.locality, prospect.province, prospect.email,
        csv_phone(prospect.phone), csv_phone(prospect.whatsapp), prospect.website, prospect.vehicle_count, prospect.daily_deliveries,
        prospect.status_label, prospect.score,
        prospect.priority, prospect.last_contact_at&.in_time_zone("America/Argentina/Buenos_Aires"), prospect.next_action,
        prospect.next_action_at&.in_time_zone("America/Argentina/Buenos_Aires"), prospect.do_not_contact?, prospect.unsubscribed_on,
        prospect.unsubscribe_reason, prospect.contact_permission, prospect.permission_on, prospect.permission_source,
        prospect.communication_preferences, prospect.bounced_emails, prospect.contact_allowed?(:email),
        prospect.contact_allowed?(:whatsapp), prospect.archived? ].map { |value| safe_csv(value) }
    end

    def render_cuit_conflict(template)
      @prospect.errors.add(:cuit, "ya pertenece a otro prospecto")
      render template, status: :unprocessable_entity
    end
  end
end
