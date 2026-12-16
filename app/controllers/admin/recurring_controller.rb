module Admin
  class RecurringController < BaseController
    def show
      @schedules = current_company.customer_schedules
        .active
        .joins(:customer)
        .merge(Customer.active)
        .includes(customer: :locality)
        .order("customers.name ASC")

      @schedules_by_weekday = @schedules.group_by(&:weekday)
      @days = [
        [ 1, "Lunes" ],
        [ 2, "Martes" ],
        [ 3, "Miércoles" ],
        [ 4, "Jueves" ],
        [ 5, "Viernes" ],
        [ 6, "Sábado" ],
        [ 7, "Domingo" ]
      ]
    end
  end
end
