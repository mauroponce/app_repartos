class RemoveNonoperationalModules < ActiveRecord::Migration[8.1]
  def up
    # These features were never deployed to production. Keep operational tasks,
    # incident history and driver notices, while discarding commercial records.
    execute <<~SQL
      DELETE FROM internal_notices WHERE workflow_task_id IN (SELECT id FROM workflow_tasks WHERE category = 'commercial');
      DELETE FROM workflow_events WHERE workflow_task_id IN (SELECT id FROM workflow_tasks WHERE category = 'commercial');
      DELETE FROM workflow_tasks WHERE category = 'commercial';
      DELETE FROM workflow_events WHERE commercial_opportunity_id IS NOT NULL;
    SQL

    remove_foreign_key :workflow_events, name: "workflow_events_commercial_opportunity_tenant"
    remove_foreign_key :workflow_tasks, name: "workflow_tasks_commercial_opportunity_tenant"
    remove_check_constraint :workflow_events, name: "workflow_event_subject"
    remove_column :workflow_events, :commercial_opportunity_id
    remove_column :workflow_tasks, :commercial_opportunity_id
    add_check_constraint :workflow_events, "num_nonnulls(incident_id, workflow_task_id) = 1", name: "workflow_event_subject"
    remove_check_constraint :workflow_tasks, name: "tasks_codes"
    add_check_constraint :workflow_tasks, "category IN ('operational', 'administrative') AND priority IN ('low', 'normal', 'high', 'urgent') AND status IN ('pending', 'in_progress', 'completed', 'cancelled')", name: "tasks_codes"

    remove_foreign_key :delivery_runs, name: "runs_cost_closer_tenant"
    remove_foreign_key :delivery_runs, column: :costs_closed_by_id
    remove_check_constraint :delivery_runs, name: "runs_cost_closure"
    remove_column :delivery_runs, :costs_closed_by_id
    remove_column :delivery_runs, :costs_closed_at
    remove_column :delivery_runs, :currency

    %i[opportunities_changed_at opportunities_evaluated_at opportunities_job_enqueued_at].each do |column|
      remove_column :companies, column
    end
    remove_column :companies, :currency
    %i[delivery_items delivery_order_items].each do |table|
      %i[unit_price unit_cost currency commercial_captured_at commercial_source].each { |column| remove_column table, column }
    end
    %i[unit_price unit_cost].each { |column| remove_column :products, column }

    %i[notification_events customer_notifications communication_consents delivery_run_costs run_stock_movements commercial_rule_settings commercial_opportunities].each do |table|
      drop_table table
    end
  end

  def down
    raise ActiveRecord::IrreversibleMigration, "Los módulos retirados no conservan sus datos"
  end
end
