module PlanningWorkspaceTestHelper
  def planning_workspace
    return response.parsed_body if response.media_type == "application/json"

    JSON.parse(css_select("[data-daily-planning-state-value]").sole["data-daily-planning-state-value"])
  end

  def workspace_run(run)
    planning_workspace.fetch("runs").find { |row| row.fetch("id") == run.id.to_s }
  end

  def initial_order_ids
    JSON.parse(css_select("[data-initial-ids]").sole["data-initial-ids"])
  end
end
