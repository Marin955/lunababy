# Queues customer emails for an order. Called after the order change has been
# committed; a failure to queue is logged rather than raised, so the customer
# never gets an error for an order or status change that did succeed.
module OrderNotifications
  # Emails the customer their confirmation and the shop a new-order alert.
  def self.order_placed(order)
    enqueue { SendOrderConfirmationJob.perform_later(order.id) }
    enqueue { SendNewOrderAlertJob.perform_later(order.id) }
  end

  # Sends the "shipped" email when the order has a shipment, otherwise a status update.
  def self.status_changed(order)
    enqueue { SendOrderStatusUpdateJob.perform_later(order.id) }
  end

  # Hands a confirmed order to the warehouse (Pakirko).
  def self.send_to_warehouse(order)
    enqueue { SubmitWarehouseOrderJob.perform_later(order.id) }
  end

  # The order was cancelled: withdraw it from the warehouse if it is not being packed yet.
  def self.cancel_at_warehouse(order)
    enqueue { CancelWarehouseOrderJob.perform_later(order.id) }
  end

  # The fiscal receipt for a paid order (issued, sent to CIS and emailed in a job).
  def self.issue_receipt(order)
    enqueue { IssueFiscalReceiptJob.perform_later(order.id) }
  end

  def self.enqueue
    yield
  rescue StandardError => e
    Rails.logger.error("[OrderNotifications] could not queue email: #{e.class}: #{e.message}")
    nil
  end
  private_class_method :enqueue
end
