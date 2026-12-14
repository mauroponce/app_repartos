class TrackAutomaticWeeklyRouteNames < ActiveRecord::Migration[8.1]
  def up
    add_column :delivery_runs, :name_auto, :boolean, null: false, default: false
    add_column :weekly_route_templates, :name_auto, :boolean, null: false, default: false

    execute <<~SQL
      UPDATE delivery_runs AS runs SET name_auto = TRUE
      FROM users AS drivers
      WHERE runs.driver_id = drivers.id
        AND runs.name = 'Ruta de ' || drivers.name || ' · ' || to_char(runs.scheduled_date, 'DD/MM/YYYY')
    SQL
    execute <<~SQL
      UPDATE delivery_runs SET name_auto = TRUE
      WHERE driver_id IS NULL AND name = 'Sin repartidor · ' || to_char(scheduled_date, 'DD/MM/YYYY')
    SQL
    execute <<~SQL
      UPDATE weekly_route_templates AS templates SET name_auto = TRUE
      WHERE EXISTS (
        SELECT 1 FROM delivery_runs AS runs
        WHERE runs.weekly_route_template_id = templates.id
          AND runs.name_auto = TRUE AND runs.name = templates.name
      )
    SQL
  end

  def down
    remove_column :weekly_route_templates, :name_auto
    remove_column :delivery_runs, :name_auto
  end
end
