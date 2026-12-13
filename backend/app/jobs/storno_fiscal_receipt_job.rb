# Cancels an order's receipt with a negative (storno) receipt and emails it.
class StornoFiscalReceiptJob < ApplicationJob
  queue_as :default

  def perform(receipt_id)
    receipt = FiscalReceipt.find(receipt_id)
    storno = receipt.storno || Fiscal::Issuer.storno!(receipt)
    Fiscal::Fiscalizer.deliver!(storno) if storno.pending? && storno.attempts.zero?
    Fiscal::Fiscalizer.email!(storno)
  end
end
