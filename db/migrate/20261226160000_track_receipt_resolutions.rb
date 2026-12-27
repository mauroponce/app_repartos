class TrackReceiptResolutions < ActiveRecord::Migration[8.1]
  def change
    add_reference :sync_operation_evidences, :resolved_payment, foreign_key: { to_table: :water_payments }
    add_reference :sync_operation_evidences, :resolved_by, foreign_key: { to_table: :users }
    add_column :sync_operation_evidences, :resolved_at, :datetime
    add_column :sync_operation_evidences, :resolution_reason, :text
  end
end
