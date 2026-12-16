module Routing
  class TwoOptOptimizer
    MAX_TWO_OPT_PASSES = 12

    def initialize(evaluator)
      @evaluator = evaluator
    end

    def optimize(stops)
      return stops.dup if stops.size <= 1

      matrix = @evaluator.build_matrix(stops)
      greedy = build_greedy_sequence(stops, matrix)
      current_eval = @evaluator.evaluate(stops, matrix: matrix)
      greedy_eval = @evaluator.evaluate(greedy, matrix: matrix)

      best_seq = greedy_eval.total_cost < current_eval.total_cost ? greedy : stops.dup
      best_cost = [ greedy_eval.total_cost, current_eval.total_cost ].min

      # Refinamiento 2-opt (inversión de sub-segmentos)
      MAX_TWO_OPT_PASSES.times do
        improved = false
        n = best_seq.size

        (0...(n - 1)).each do |i|
          ((i + 1)...n).each do |j|
            candidate = best_seq.dup
            candidate[i..j] = candidate[i..j].reverse
            cost = @evaluator.evaluate(candidate, matrix: matrix).total_cost
            if cost + 0.05 < best_cost
              best_seq = candidate
              best_cost = cost
              improved = true
            end
          end
        end

        break unless improved
      end

      # Refinamiento Or-opt (reubicación individual para ventanas horarias estrictas)
      if best_seq.size <= 60
        3.times do
          improved = false
          n = best_seq.size
          (0...n).each do |i|
            item = best_seq[i]
            reduced = best_seq.dup
            reduced.delete_at(i)
            (0..reduced.size).each do |j|
              next if j == i
              candidate = reduced.dup.insert(j, item)
              cost = @evaluator.evaluate(candidate, matrix: matrix).total_cost
              if cost + 0.05 < best_cost
                best_seq = candidate
                best_cost = cost
                improved = true
                break
              end
            end
            break if improved
          end
          break unless improved
        end
      end

      best_seq
    end

    private

    def build_greedy_sequence(stops, matrix)
      remaining = stops.dup
      ordered = []

      while remaining.any?
        best_next = nil
        best_cost = Float::INFINITY

        remaining.each do |candidate|
          cost = @evaluator.evaluate(ordered + [ candidate ], matrix: matrix).total_cost
          if cost < best_cost
            best_cost = cost
            best_next = candidate
          end
        end

        ordered << best_next
        remaining.delete(best_next)
      end

      ordered
    end
  end
end
