class AddContentDigestToOperationImportGroups < ActiveRecord::Migration[8.1]
  def change
    add_column :operation_import_groups, :content_digest, :string
    add_check_constraint :operation_import_groups,
      "content_digest IS NULL OR content_digest ~ '^[0-9a-f]{64}$'", name: "operation_groups_content_digest"
  end
end
