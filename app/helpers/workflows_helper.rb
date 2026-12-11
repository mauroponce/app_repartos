module WorkflowsHelper
  def workflow_select_data(key)
    kind = { customer_id: "customer", product_id: "product", run_id: "route", delivery_run_id: "route", driver_id: "driver", assigned_to_id: "manager", assignee_id: "staff", auto_assignee_id: "manager" }.fetch(key.to_sym)
    { controller: "workflow-select", workflow_select_kind_value: kind, workflow_select_url_value: workflow_lookup_path }
  end

  def workflow_change_value(field, raw, names)
    values = raw.is_a?(Array) ? raw : [ raw ]
    values.map do |value|
      if value.nil?
        "Sin informar"
      elsif field.end_with?("_id")
        names[value.to_i] || "Usuario ##{value}"
      elsif field == "priority"
        Incident::PRIORITIES[value] || value
      elsif field == "category"
        WorkflowTask::CATEGORIES[value] || value
      elsif field == "visit_status"
        operation_status(value)
      elsif field == "status"
        Incident::STATUSES.merge(WorkflowTask::STATUSES)[value] || value
      elsif field.end_with?("_at")
        workflow_date(Time.iso8601(value.to_s))
      else
        value
      end
    end.join(" → ")
  end

  def workflow_date(value)
    value ? l(value.in_time_zone(Current.company.time_zone), format: :short) : "Sin informar"
  end

  def workflow_badge(record)
    labels = record.class::STATUSES
    tag.span(labels.fetch(record.status), class: "workflow-badge #{record.status}")
  end

  def workflow_counts
    @workflow_counts ||= { incidents: Current.company.incidents.unresolved.count,
      tasks: Current.company.workflow_tasks.unfinished.count }
  end
end
