class AllowFileAttachmentsForStopEvidences < ActiveRecord::Migration[8.1]
  def change
    remove_check_constraint :stop_evidences, name: "stop_evidences_valid_kind"
    add_check_constraint :stop_evidences,
      "kind IN ('photo', 'signature', 'attachment')",
      name: "stop_evidences_valid_kind"
  end
end
