class AddCollectionExceptionReasonToStops < ActiveRecord::Migration[8.1]
  def change
    add_column :stops, :collection_exception_reason, :string
  end
end
