class CustomerImport < ApplicationRecord
  include TenantScoped

  STATUSES = %w[pending normalizing geocoding ready_for_review committing completed failed].freeze
  STATUS_LABELS = {
    "pending" => "Pendiente",
    "normalizing" => "Normalizando direcciones (IA)",
    "geocoding" => "Geocodificando (LocationIQ)",
    "ready_for_review" => "Listo para revisar",
    "committing" => "Guardando clientes",
    "completed" => "Completado",
    "failed" => "Con error"
  }.freeze

  belongs_to :uploaded_by, class_name: "User"
  has_many :rows, class_name: "CustomerImportRow", dependent: :destroy
  has_one_attached :source_file

  validates :status, inclusion: { in: STATUSES }

  def progress_percentage
    return 0 if total_rows.to_i <= 0
    ((processed_rows.to_f / total_rows) * 100).round.clamp(0, 100)
  end

  def recalculate_counters!
    counts = rows.where(excluded: false).group(:location_status).count
    update!(
      total_rows: rows.count,
      confirmed_count: counts["confirmed"].to_i,
      needs_review_count: counts["needs_review"].to_i,
      unlocated_count: counts["unlocated"].to_i
    )
  end

  def in_progress?
    %w[pending normalizing geocoding committing].include?(status)
  end

  def stream_key
    [ company, self ]
  end

  def broadcast_progress!
    Turbo::StreamsChannel.broadcast_replace_to(
      stream_key,
      target: ActionView::RecordIdentifier.dom_id(self, :progress),
      partial: "admin/customer_imports/progress",
      locals: { import: self }
    )
  end

  def broadcast_workspace!
    Turbo::StreamsChannel.broadcast_replace_to(
      stream_key,
      target: ActionView::RecordIdentifier.dom_id(self, :workspace),
      partial: "admin/customer_imports/workspace",
      locals: { import: self }
    )
  end
end
