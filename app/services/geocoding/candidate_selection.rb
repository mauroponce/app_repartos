module Geocoding
  module CandidateSelection
    module_function

    # Un resultado exacto desplaza aproximaciones; lugares distintos siguen siendo ambiguos.
    def preferred(candidates)
      exact = candidates.select { |candidate| candidate.precise && candidate.location_status == "confirmed" }
      exact.presence || candidates
    end

    def unambiguous(candidates)
      matches = preferred(candidates)
      return nil if matches.empty?
      return matches.first if matches.one?

      first = matches.first
      return nil unless matches.all? do |candidate|
        candidate.precision == first.precision &&
          Routing::DistanceCalculator.haversine_km(
            [ first.latitude.to_f, first.longitude.to_f ],
            [ candidate.latitude.to_f, candidate.longitude.to_f ]
          ).to_f <= 0.015
      end

      first
    end

    def display(candidates)
      selected = unambiguous(candidates)
      selected ? [ selected ] : preferred(candidates)
    end
  end
end
