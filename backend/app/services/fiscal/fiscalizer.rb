module Fiscal
  # Sends a stored receipt to CIS and records the outcome, and emails receipts.
  module Fiscalizer
    module_function

    # true once the receipt has its JIR. A failure is recorded, never raised:
    # the receipt stays pending and is retried as a late delivery.
    def deliver!(receipt, client: Client.new)
      return true if receipt.fiscalized?

      late = receipt.attempts.positive?
      jir = client.fiscalize(receipt, late_delivery: late)
      receipt.update!(jir: jir, status: :fiscalized, fiscalized_at: Time.current, late_delivery: late,
                      attempts: receipt.attempts + 1, last_attempt_at: Time.current, last_error: nil)
      true
    rescue Client::Error, Certificate::Error => e
      Rails.logger.error("[Fiscal] receipt #{receipt.number} not fiscalized: #{e.message}")
      receipt.update!(attempts: receipt.attempts + 1, last_attempt_at: Time.current, last_error: e.message.truncate(1000))
      false
    end

    def email!(receipt)
      return if receipt.emailed_at

      ReceiptMailer.receipt(receipt).deliver_now
      receipt.update!(emailed_at: Time.current)
    end
  end
end
