module ContainerBalances
  class Audit
    Finding = Data.define(:code, :customer_id, :type_id, :movement_id, :detail)

    def initialize(company:)
      @company = company
    end

    def call
      findings = []
      @company.customer_container_balances.find_each do |balance|
        movements = @company.water_container_movements.where(customer_id: balance.customer_id,
          returnable_container_type_id: balance.returnable_container_type_id).order(:id).to_a
        count = movements.find { |entry| entry.id == balance.last_physical_count_movement_id }
        add(findings, "unbacked_opening", balance, nil, "Apertura confirmada sin movimiento verificable") if balance.opening_known? &&
          movements.none? { |entry| %w[initial balance_correction].include?(entry.kind) }
        add(findings, "unverified_legacy", balance, nil, "Cantidad histórica pendiente de confirmar") if balance.historical_unverified?
        add(findings, "invalid_count_reference", balance, nil, "Referencia de conteo físico inexistente") if balance.last_physical_count_movement_id && !count
        add(findings, "invalid_count_reference", balance, count, "La referencia no corresponde a un conteo físico") if count &&
          !%w[initial balance_correction].include?(count.kind)
        add(findings, "negative_quantity", balance, nil, "Cantidad negativa") if balance.quantity.negative?
        last_applied = nil
        sources = {}
        movements.each do |movement|
          if movement.balance_after != movement.balance_before + movement.delta
            add(findings, "invalid_delta", balance, movement, "La diferencia no coincide")
          end
          if movement.applied_to_balance?
            if last_applied && movement.balance_before != last_applied.balance_after
              add(findings, "broken_ledger", balance, movement, "La cantidad anterior no coincide con el movimiento aplicado previo")
            end
            last_applied = movement
          elsif count.nil? || movement.id > count.id
            add(findings, "pending_reconciliation", balance, movement, "Movimiento posterior al último conteo pendiente de conciliación")
          end
          if %w[initial balance_correction].include?(movement.kind) && movement.physical_count_reference_id
            expected = movements.reverse.find { |entry| entry.id < movement.id }&.id || 0
            if movement.physical_count_reference_id != expected
              add(findings, "invalid_count_reference", balance, movement, "El conteo no apunta al último movimiento previo")
            end
          end
          source = if movement.sync_operation_id
            [ "sync", movement.sync_operation_id ]
          elsif movement.water_closure_correction_id
            [ "correction", movement.water_closure_correction_id ]
          elsif movement.kind == "closure"
            [ "closure", movement.stop_id ]
          end
          if source && sources[source]
            add(findings, "duplicate_movement", balance, movement, "Origen repetido en movimiento ##{sources[source]}")
          end
          sources[source] = movement.id if source
          add(findings, "invalid_association", balance, movement, "Origen o empresa inconsistente") unless valid_associations?(movement, balance)
        end
        if last_applied && last_applied.balance_after != balance.quantity
          add(findings, "balance_mismatch", balance, last_applied, "Cantidad actual distinta del último movimiento aplicado")
        end
        if movements.empty? && balance.quantity != 0
          add(findings, "unbacked_quantity", balance, nil, "Cantidad sin movimientos")
        end
        if movements.any? { |entry| !entry.applied_to_balance? && (count.nil? || entry.id > count.id) } && !balance.needs_review?
          add(findings, "missing_review_flag", balance, nil, "Hay operaciones pendientes sin marca de revisión")
        end
      end
      orphan_movements(findings)
      missing_legacy_visits(findings)
      findings
    end

    private

    def add(findings, code, balance, movement, detail)
      findings << Finding.new(code: code, customer_id: balance.customer_id,
        type_id: balance.returnable_container_type_id, movement_id: movement&.id, detail: detail)
    end

    def valid_associations?(movement, balance)
      return false unless movement.company_id == balance.company_id && movement.customer_id == balance.customer_id
      return false if movement.stop && (movement.stop.company_id != balance.company_id || movement.stop.customer_id != balance.customer_id)
      return false if movement.sync_operation && (movement.sync_operation.company_id != balance.company_id ||
        movement.sync_operation.stop_id.present? && movement.sync_operation.stop_id != movement.stop_id)
      return false if movement.water_closure_correction && (movement.water_closure_correction.company_id != balance.company_id ||
        movement.water_closure_correction.stop_id != movement.stop_id)
      return false if movement.actor && movement.actor.company_id != balance.company_id
      return false if movement.kind == "closure" && !movement.stop_id
      return false if movement.kind == "correction" && !movement.stop_id
      true
    end

    def orphan_movements(findings)
      @company.water_container_movements.where.not(
        id: @company.water_container_movements.joins("INNER JOIN customer_container_balances balances ON balances.company_id = water_container_movements.company_id AND balances.customer_id = water_container_movements.customer_id AND balances.returnable_container_type_id = water_container_movements.returnable_container_type_id").select(:id)
      ).find_each do |movement|
        findings << Finding.new(code: "orphan_movement", customer_id: movement.customer_id,
          type_id: movement.returnable_container_type_id, movement_id: movement.id, detail: "No existe una cantidad asociada")
      end
    end

    def missing_legacy_visits(findings)
      @company.stops.where(status: %w[delivered partially_delivered no_purchase]).find_each do |stop|
        [ 20, 12 ].each do |size|
          net = stop.public_send("water_delivered_#{size}l") - stop.public_send("water_returned_#{size}l")
          next if net.zero?
          type = @company.returnable_container_types.find_by(historical_key: "water_#{size}l")
          next unless type
          next if @company.water_container_movements.where(stop_id: stop.id, returnable_container_type_id: type.id).exists?

          findings << Finding.new(code: "possible_missing_visit", customer_id: stop.customer_id,
            type_id: type.id, movement_id: nil, detail: "Visita ##{stop.id} sin movimiento; comprobar el período histórico")
        end
      end
    end
  end
end
