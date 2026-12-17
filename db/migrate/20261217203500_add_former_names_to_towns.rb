class AddFormerNamesToTowns < ActiveRecord::Migration[8.0]
  def change
    add_column :towns, :former_names, :text
  end
end
