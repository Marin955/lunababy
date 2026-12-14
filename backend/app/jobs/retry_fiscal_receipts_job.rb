# Every 10 minutes: sends receipts CIS has not confirmed yet (marked as late
# delivery), and alerts the shop once one is 24 h old: the legal limit is
# 2 working days from the failed connection.
class RetryFiscalReceiptsJob < ApplicationJob
  queue_as :default

  ALERT_AFTER = 24.hours

  def perform
    return unless Fiscal::Config.enabled?

    FiscalReceipt.awaiting_cis.where(environment: Fiscal::Config.environment).find_each do |receipt|
      Fiscal::Fiscalizer.deliver!(receipt)
    end

    overdue = FiscalReceipt.pending.where(overdue_alerted_at: nil).where(issued_at: ...ALERT_AFTER.ago).includes(:order).to_a
    return if overdue.empty?

    ReceiptMailer.overdue(overdue).deliver_now
    FiscalReceipt.where(id: overdue.map(&:id)).update_all(overdue_alerted_at: Time.current)
  end
end
