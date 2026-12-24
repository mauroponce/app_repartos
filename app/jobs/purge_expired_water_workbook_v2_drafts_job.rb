class PurgeExpiredWaterWorkbookV2DraftsJob < ApplicationJob
  queue_as :default

  def perform
    WaterWorkbookV2Draft.where("expires_at <= ?", Time.current).find_each do |draft|
      draft.with_lock do
        draft.destroy! if draft.expired?
      end
    end
  end
end
