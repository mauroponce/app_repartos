module Imports
  module RecurrenceOverlap
    module_function

    def start_for(existing_start:, existing_interval:, interval:, anchor:)
      return anchor || Date.current unless existing_start
      return existing_start unless anchor
      return anchor if existing_interval != interval
      return anchor if interval == 2 && !possible?(interval_a: 2, start_a: existing_start, interval_b: 2, start_b: anchor)

      existing_start
    end

    # Semanal coincide con ambas fases; una fecha desconocida se trata como conflicto posible.
    def possible?(interval_a:, start_a:, interval_b:, start_b:, end_a: nil, end_b: nil, weekday: nil, as_of: Date.current)
      if interval_a == 2 && interval_b == 2 && start_a && start_b
        week_a = start_a - (start_a.cwday - 1)
        week_b = start_b - (start_b.cwday - 1)
        return false if ((week_a - week_b).to_i / 7).odd?
      end
      return true unless weekday

      first = [ start_a, start_b, as_of ].compact.max
      last = [ end_a, end_b ].compact.min
      first += (weekday - first.cwday) % 7
      first_week = first - (first.cwday - 1)
      week_a = start_a && start_a - (start_a.cwday - 1)
      week_b = start_b && start_b - (start_b.cwday - 1)
      if interval_a == 2 && week_a && ((first_week - week_a).to_i / 7).odd?
        first += 7.days
      elsif interval_b == 2 && week_b && ((first_week - week_b).to_i / 7).odd?
        first += 7.days
      end
      last.nil? || first <= last
    end
  end
end
