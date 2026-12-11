class WorkflowCountsController < WorkflowManagementController
  def show
    render json: { counts: helpers.workflow_counts, revision: [ Current.company.workflow_events.maximum(:id), Current.company.internal_notices.where(user: Current.user).unread.count ] }
  end
end
