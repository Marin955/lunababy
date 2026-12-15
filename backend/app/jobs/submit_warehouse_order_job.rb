# Sends a confirmed order to Pakirko (right after card payment, or when a
# cash-on-delivery order is placed). SyncWarehouseOrdersJob retries the ones
# that did not go through.
class SubmitWarehouseOrderJob < ApplicationJob
  queue_as :default

  def perform(order_id)
    return unless Pakirko::Config.enabled?

    Pakirko::OrderSync.submit!(Order.find(order_id))
  end
end
