class StorePostponementTimeAsLocalText < ActiveRecord::Migration[8.1]
  def up
    execute "ALTER TABLE stops ALTER COLUMN postponement_time TYPE varchar USING to_char(postponement_time, 'HH24:MI')"
  end

  def down
    execute "ALTER TABLE stops ALTER COLUMN postponement_time TYPE time USING postponement_time::time"
  end
end
