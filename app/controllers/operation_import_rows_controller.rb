class OperationImportRowsController < ManagementController
  before_action :set_row

  def edit
    @product_matches = Current.company.products.where(name_key: OperationImports::Normalizer.key(@row.original["nombre_producto"]))
      .order(:id).limit(30)
  end

  def update
    return redirect_to operation_import_path(@import), alert: "Esperá a que termine la confirmación." unless @import.state.in?(%w[review finished])
    unless @row.operation_import_group&.state.in?(%w[review ready pending conflict])
      return redirect_to operation_import_path(@import), alert: "Esta fila ya no se puede corregir."
    end
    submitted = params.expect(row: OperationImports::Reader::NORMALIZED_HEADERS.map(&:to_sym) + %i[product_id new_product]).to_h
    raw = @row.data.slice(*OperationImports::Reader::NORMALIZED_HEADERS).merge(submitted.slice(*OperationImports::Reader::NORMALIZED_HEADERS))
    data, issues = OperationImports::Normalizer.call(raw)
    if submitted["new_product"] == "1"
      data["new_product"] = true
    elsif submitted["product_id"].present?
      product = Current.company.products.find(submitted["product_id"])
      unless product.name_key == OperationImports::Normalizer.key(data["nombre_producto"]) && product.active?
        return redirect_to edit_operation_import_row_path(@import, @row), alert: "El producto elegido no coincide con la fila."
      end
      data["product_id"] = product.id
    end
    @import.with_lock do
      return redirect_to operation_import_path(@import), alert: "Esperá a que termine la confirmación." unless @import.state.in?(%w[review finished])
      @row.reload
      old_group = @row.operation_import_group
      unless old_group&.state.in?(%w[review ready pending conflict])
        return redirect_to operation_import_path(@import), alert: "Esta fila ya no se puede corregir."
      end
      target = @import.groups.find_by(group_key: data["group_key"])
      if target && target != old_group
        fields = %w[cliente calle localidad codigo_cliente repartidor tipo_pedido fecha_puntual dia_semana hora_desde hora_hasta hora_preferida orden_visita referencia_pedido]
        unless target.state.in?(%w[review ready pending]) && fields.all? { |field| target.data[field] == data[field] }
          return redirect_to edit_operation_import_row_path(@import, @row), alert: "El grupo de destino tiene otros datos o ya fue guardado."
        end
      end
      unless target
        same_people = data["customer_key"] == old_group.data["customer_key"] && data["driver_key"] == old_group.data["driver_key"]
        target = @import.groups.create!(company: Current.company, group_key: data["group_key"], data: data,
          decisions: same_people ? old_group.decisions : {})
      end
      @row.update!(data: data, issues: issues, operation_import_group: target)
      processor = OperationImports::Processor.new(@import)
      processor.refresh_group!(target)
      processor.refresh_group!(old_group) if old_group != target
    end
    redirect_to operation_import_path(@import), notice: "Fila corregida y analizada."
  end

  private

  def set_row
    @import = Current.company.operation_imports.find(params[:operation_import_id])
    @row = @import.rows.find(params[:id])
  end
end
