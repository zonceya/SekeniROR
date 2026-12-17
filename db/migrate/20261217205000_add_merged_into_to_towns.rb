class AddMergedIntoToTowns < ActiveRecord::Migration[8.0]
  def change
    add_reference :towns, :merged_into, type: :integer, null: true, index: true,
                  foreign_key: { to_table: :towns }
  end
end
