class AddPakirkoWarehouseFields < ActiveRecord::Migration[8.1]
  def change
    # The SKU Pakirko gives each gift box when it is stocked there. Orders for a
    # box without one are held back (and flagged in admin) instead of being sent.
    add_column :bundles, :warehouse_sku, :string
    add_index :bundles, :warehouse_sku, unique: true, where: "warehouse_sku IS NOT NULL"

    # The order's copy in Pakirko's WMS.
    change_table :orders, bulk: true do |t|
      t.integer :warehouse_order_id
      t.string :warehouse_state
      t.datetime :warehouse_sent_at
      t.datetime :warehouse_synced_at
      t.text :warehouse_error
      t.integer :warehouse_attempts, null: false, default: 0
    end
    add_index :orders, :warehouse_order_id, unique: true, where: "warehouse_order_id IS NOT NULL"
  end
end
