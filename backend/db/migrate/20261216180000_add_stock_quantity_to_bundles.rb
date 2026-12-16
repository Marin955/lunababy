class AddStockQuantityToBundles < ActiveRecord::Migration[8.1]
  # The warehouse stocks packed boxes, so each box gets its own count. Until now
  # it was worked out from the loose products inside, which counted the products a
  # box shares with its Plus version twice: 9 Prvi zalogaji and 5 Prvi zalogaji
  # Plus showed as 14 Prvi zalogaji.

  class MBundle < ActiveRecord::Base
    self.table_name = "bundles"
  end

  # Packed boxes counted by the owner on 2026-12-16, by Pakirko SKU.
  COUNTED = { "LB-001" => 9, "LB-002" => 5, "LB-003" => 14, "LB-004" => 7, "LB-005" => 5 }.freeze

  def up
    add_column :bundles, :stock_quantity, :integer, default: 0, null: false
    add_check_constraint :bundles, "stock_quantity >= 0", name: "bundles_stock_quantity_not_negative"

    # Any other box starts with what the shop showed for it so far.
    execute <<~SQL
      UPDATE bundles SET stock_quantity = computed.stock
      FROM (SELECT bi.bundle_id, MIN(p.stock_quantity / bi.quantity) AS stock
            FROM bundle_items bi JOIN products p ON p.id = bi.product_id
            GROUP BY bi.bundle_id) computed
      WHERE computed.bundle_id = bundles.id
    SQL

    MBundle.reset_column_information
    COUNTED.each do |sku, count|
      updated = MBundle.where(warehouse_sku: sku).update_all(stock_quantity: count, updated_at: Time.current)
      say "#{sku}: #{updated.zero? ? 'no box has this SKU, set its stock in admin' : count}"
    end
  end

  def down
    remove_check_constraint :bundles, name: "bundles_stock_quantity_not_negative"
    remove_column :bundles, :stock_quantity
  end
end
