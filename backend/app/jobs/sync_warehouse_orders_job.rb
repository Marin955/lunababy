# Every 10 minutes (config/recurring.yml): sends confirmed orders that have not
# reached Pakirko yet (Pakirko was down, or a box had no SKU), then reads the
# state of open orders and moves them forward. Pakirko allows 120 requests a
# minute, so each run handles at most BATCH orders of each kind.
class SyncWarehouseOrdersJob < ApplicationJob
  queue_as :default

  BATCH = 40

  def perform
    return unless Pakirko::Config.enabled?

    client = Pakirko::Client.new
    unsent.each { |order| Pakirko::OrderSync.submit!(order, client: client) }
    open_orders.each { |order| Pakirko::OrderSync.sync!(order, client: client) }
  end

  private

  def unsent
    Order.where(warehouse_order_id: nil, status: Pakirko::OrderSync::SENDABLE_STATUSES)
         .where(created_at: 30.days.ago..)
         .order(:created_at).limit(BATCH)
         .select { |order| Pakirko::OrderSync.sendable?(order) }
  end

  def open_orders
    Order.where.not(warehouse_order_id: nil).where(status: %w[confirmed processing shipped])
         .order(Arel.sql("warehouse_synced_at ASC NULLS FIRST")).limit(BATCH)
  end
end
