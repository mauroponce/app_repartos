class Current < ActiveSupport::CurrentAttributes
  attribute :session, :support_access
  delegate :user, to: :session, allow_nil: true

  def company
    user&.company
  end
end
