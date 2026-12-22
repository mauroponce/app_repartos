module Admin
  class RecurringController < BaseController
    DAYS = [
      [ 1, "Lunes" ], [ 2, "Martes" ], [ 3, "Miércoles" ], [ 4, "Jueves" ],
      [ 5, "Viernes" ], [ 6, "Sábado" ], [ 7, "Domingo" ]
    ].freeze

    def show
      @days = DAYS
      @weekday = params[:weekday].to_i.between?(1, 7) ? params[:weekday].to_i : Date.current.cwday

      base = current_company.customer_schedules
        .active
        .joins(:customer)
        .merge(Customer.active)

      @counts = base.group(:weekday).count
      @drivers = current_company.users.where(role: "driver", active: true).order(:name)

      schedules = base.where(weekday: @weekday).includes(customer: [ :locality, :usual_driver ])

      if params[:q].present?
        q = "%#{ActiveRecord::Base.sanitize_sql_like(params[:q].strip)}%"
        schedules = schedules.left_joins(customer: :locality).where(
          "customers.name ILIKE :q OR customers.code ILIKE :q OR customers.street ILIKE :q OR customers.street_number ILIKE :q OR localities.name ILIKE :q",
          q: q
        )
      end

      case params[:driver]
      when "none" then schedules = schedules.where(customers: { usual_driver_id: nil })
      when /\A\d+\z/ then schedules = schedules.where(customers: { usual_driver_id: params[:driver] })
      end

      schedules = schedules.where(interval_weeks: params[:interval]) if %w[1 2].include?(params[:interval])

      @schedules = schedules.to_a.sort_by { |s| [ time_sort_key(s), s.customer.display_name.downcase ] }
      @packages_total = @schedules.sum { |s| s.customer.default_packages_count.to_i }
    end

    private

    # Minutos desde medianoche; "Sin horario" al final.
    def time_sort_key(schedule)
      t = case schedule.effective_time_window_mode.presence || "any"
      when "window" then schedule.effective_window_start
      when "preferred" then schedule.effective_preferred_time
      when "morning" then return 9 * 60
      when "afternoon" then return 14 * 60
      end
      t ? t.hour * 60 + t.min : 24 * 60
    end
  end
end
