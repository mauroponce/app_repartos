class PurgeUnattachedDriverUploadsJob < ApplicationJob
  def perform
    ActiveStorage::Blob.unattached
      .where(service_name: "cloudflare_r2")
      .where("metadata::jsonb ? 'rutahoy_uploaded_by_id'")
      .where(created_at: ...30.days.ago)
      .find_each(batch_size: 100, &:purge_later)
  end
end
