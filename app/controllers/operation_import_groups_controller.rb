class OperationImportGroupsController < ManagementController
  def update
    batch = Current.company.operation_imports.find(params[:operation_import_id])
    group = batch.groups.find(params[:id])
    notice = nil
    batch.with_lock do
      unless batch.state.in?(%w[review finished]) && group.reload.state.in?(%w[review ready excluded pending conflict])
        return redirect_to operation_import_path(batch), alert: "El grupo ya fue guardado o se está confirmando."
      end
      case params[:decision].to_s
      when "exclude", "pending"
        group.update!(state: params[:decision] == "exclude" ? "excluded" : "pending")
      when "use", "create"
        customer = Current.company.customers.find(params[:customer_id]) if params[:customer_id].present?
        driver = Current.company.driver_profiles.find(params[:driver_profile_id]) if params[:driver_profile_id].present?
        if params[:decision] == "use" && !customer && !driver
          return redirect_to operation_import_path(batch), alert: "Elegí al menos una coincidencia."
        end
        corrections = params.permit(:cliente, :calle, :localidad, :repartidor).to_h
        updates = group.rows.order(:id).map do |row|
          input = row.data.slice(*OperationImports::Reader::NORMALIZED_HEADERS).merge(corrections)
          data, issues = OperationImports::Normalizer.call(input)
          data["product_id"] = row.data["product_id"] if row.data["product_id"].present?
          data["new_product"] = true if row.data["new_product"]
          [ row, data, issues ]
        end
        return redirect_to operation_import_path(batch), alert: "El grupo no tiene filas." if updates.empty?
        destination = batch.groups.find_by(group_key: updates.first[1]["group_key"])
        destination = nil if destination == group
        if destination
          fields = %w[cliente calle localidad codigo_cliente repartidor tipo_pedido fecha_puntual dia_semana hora_desde hora_hasta hora_preferida orden_visita referencia_pedido]
          compatible = destination.state.in?(%w[review ready pending]) &&
            fields.all? { |field| destination.data[field] == updates.first[1][field] } &&
            (destination.decisions.blank? || group.decisions.blank? || destination.decisions == group.decisions)
          unless compatible
            return redirect_to operation_import_path(batch), alert: "El grupo coincide con otro pedido, pero sus datos o decisiones difieren. Corregí las filas por separado."
          end
        end
        decisions = group.decisions.merge(
          "customer_id" => params.key?(:customer_id) ? customer&.id : group.decisions["customer_id"],
          "driver_profile_id" => params.key?(:driver_profile_id) ? driver&.id : group.decisions["driver_profile_id"],
          "new_customer" => params.key?(:new_customer) ? params[:new_customer] == "1" : group.decisions["new_customer"],
          "new_driver" => params.key?(:new_driver) ? params[:new_driver] == "1" : group.decisions["new_driver"])
        if destination && destination.decisions.blank?
          destination.update!(decisions: decisions)
        else
          group.update!(decisions: decisions)
        end
        updates.each { |row, data, issues| row.update!(data: data, issues: issues, operation_import_group: destination || group) }
        if destination
          group.destroy!
          OperationImports::Processor.new(batch).refresh_group!(destination)
          notice = "Grupos compatibles fusionados y analizados."
        else
          OperationImports::Processor.new(batch).refresh_group!(group)
          notice = "Grupo corregido y analizado."
        end
      end
    end
    redirect_to operation_import_path(batch), notice: notice
  end
end
