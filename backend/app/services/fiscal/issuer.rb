module Fiscal
  # Creates receipts: numbers them, computes the ZKI and stores them before
  # anything is sent, so a receipt exists even when CIS is unreachable.
  module Issuer
    class NotConfigured < StandardError; end

    module_function

    # The sale receipt for a paid order (idempotent: returns the existing one).
    def sale!(order, payment_code:, issued_at: Time.current)
      existing = order.sale_receipt
      return existing if existing

      create!(order: order, kind: "sale", total: order.total, payment_code: payment_code, issued_at: issued_at)
    rescue ActiveRecord::RecordNotUnique
      order.reload.sale_receipt
    end

    # A negative receipt cancelling `receipt` (refund or cancelled sale).
    def storno!(receipt, issued_at: Time.current)
      raise ArgumentError, "only a sale receipt can be cancelled" unless receipt.sale_kind?
      return receipt.storno if receipt.storno

      create!(order: receipt.order, kind: "storno", original_receipt: receipt, total: -receipt.total,
              payment_code: receipt.payment_code, issued_at: issued_at)
    rescue ActiveRecord::RecordNotUnique
      receipt.reload.storno
    end

    def create!(order:, kind:, total:, payment_code:, issued_at:, original_receipt: nil)
      ensure_configured!
      certificate = Certificate.current
      year = Format.local(issued_at).year

      FiscalReceipt.transaction do
        number = FiscalReceipt.next_sequence_number(premises: Config.premises, device: Config.device, year: year)
        zki = Zki.compute(certificate: certificate, oib: Config.oib, issued_at: issued_at, sequence_number: number,
                          premises: Config.premises, device: Config.device, total_cents: total)

        FiscalReceipt.create!(
          order: order, kind: kind, original_receipt: original_receipt,
          year: year, sequence_number: number, premises_code: Config.premises, device_code: Config.device,
          issued_at: issued_at, total: total, payment_code: payment_code,
          seller_oib: Config.oib, operator_oib: Config.operator_oib, environment: Config.environment, zki: zki
        )
      end
    end

    def ensure_configured!
      missing = Config.missing
      raise NotConfigured, "fiscalization is missing #{missing.join(', ')}" if missing.any?
    end
  end
end
