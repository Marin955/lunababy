class CreateFiscalReceipts < ActiveRecord::Migration[8.1]
  def change
    create_table :fiscal_receipts, id: :uuid do |t|
      t.references :order, type: :uuid, null: false, foreign_key: true
      # sale, or storno (a negative receipt cancelling original_receipt)
      t.string :kind, null: false, default: "sale"
      t.references :original_receipt, type: :uuid, foreign_key: { to_table: :fiscal_receipts }

      # Receipt number "sequence_number/premises_code/device_code", restarting at 1 every calendar year.
      t.integer :year, null: false
      t.integer :sequence_number, null: false
      t.string :premises_code, null: false
      t.string :device_code, null: false

      t.datetime :issued_at, null: false
      t.integer :total, null: false # cents, negative for a storno
      t.string :payment_code, null: false # K card, G cash, T bank transfer, O other
      t.string :seller_oib, null: false
      t.string :operator_oib, null: false
      t.string :environment, null: false # test or production CIS

      t.string :zki, null: false
      t.string :jir
      t.string :status, null: false, default: "pending" # pending, fiscalized
      t.boolean :late_delivery, null: false, default: false # sent to CIS after the first attempt failed (NakDost)
      t.integer :attempts, null: false, default: 0
      t.datetime :last_attempt_at
      t.text :last_error
      t.datetime :fiscalized_at
      t.datetime :emailed_at
      t.datetime :overdue_alerted_at

      t.timestamps
    end

    add_index :fiscal_receipts, [ :premises_code, :device_code, :year, :sequence_number ], unique: true,
              name: "index_fiscal_receipts_on_number"
    add_index :fiscal_receipts, :order_id, unique: true, where: "kind = 'sale'", name: "index_fiscal_receipts_one_sale_per_order"
    add_index :fiscal_receipts, :original_receipt_id, unique: true, where: "kind = 'storno'",
              name: "index_fiscal_receipts_one_storno_per_receipt"
    add_index :fiscal_receipts, :status
  end
end
