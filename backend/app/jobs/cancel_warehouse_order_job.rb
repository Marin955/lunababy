# The order was cancelled in admin: delete it in Pakirko if it is still "New",
# otherwise flag it on the admin page for cancelling with Pakirko directly.
class CancelWarehouseOrderJob < ApplicationJob
  queue_as :default

  def perform(order_id)
    return unless Pakirko::Config.enabled?

    Pakirko::OrderSync.cancel!(Order.find(order_id))
  end
end
