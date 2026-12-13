# Issues, fiscalizes and emails the receipt for a paid order: right after a
# Stripe payment, or when a cash-on-delivery order is marked delivered.
# If CIS does not answer, the customer still gets the receipt with its ZKI and
# RetryFiscalReceiptsJob delivers it to CIS later (naknadna dostava).
class IssueFiscalReceiptJob < ApplicationJob
  queue_as :default

  def perform(order_id)
    return unless Fiscal::Config.enabled?

    order = Order.find(order_id)
    return unless order.payment_paid?

    receipt = order.sale_receipt || Fiscal::Issuer.sale!(order, payment_code: Fiscal::PaymentCode.for(order))
    Fiscal::Fiscalizer.deliver!(receipt) if receipt.pending? && receipt.attempts.zero?
    Fiscal::Fiscalizer.email!(receipt)
  end
end
