# Emails the shop about a new order: paid by card, or placed as cash on delivery.
class SendNewOrderAlertJob < ApplicationJob
  queue_as :default

  # The shop packs orders from this email, so a mail server hiccup must not lose it.
  retry_on StandardError, wait: :polynomially_longer, attempts: 5

  def perform(order_id)
    OrderMailer.new_order(Order.find(order_id)).deliver_now
  end
end
