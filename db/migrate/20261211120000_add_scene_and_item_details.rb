class AddSceneAndItemDetails < ActiveRecord::Migration[8.1]
  def change
    add_column :game_sessions, :scene_context, :json, default: {}, null: false
    add_column :inventory_items, :template, :string, default: "misc", null: false
    add_column :inventory_items, :icon_material, :string, default: "plain", null: false
    add_column :inventory_items, :reserved, :boolean, default: false, null: false
  end
end
