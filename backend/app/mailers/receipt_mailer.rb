# The fiscal receipt as a PDF, and alerts to the shop when one is not fiscalized in time.
class ReceiptMailer < ApplicationMailer
  SHOP_INBOX = ENV.fetch("CONTACT_EMAIL", "info@lunababy.eu")

  def receipt(fiscal_receipt)
    @receipt = fiscal_receipt
    @order = fiscal_receipt.order
    @locale = @order.language == "en" ? "en" : "hr"
    pdf = Fiscal::ReceiptPdf.new(fiscal_receipt, locale: @locale)
    attachments[pdf.filename] = { mime_type: "application/pdf", content: pdf.render }

    subject = if fiscal_receipt.storno_kind?
      @locale == "en" ? "Cancellation receipt for order #{@order.order_number}" : "Storno računa za narudžbu #{@order.order_number}"
    else
      @locale == "en" ? "Receipt for order #{@order.order_number}" : "Račun za narudžbu #{@order.order_number}"
    end
    mail(to: @order.customer_email, subject: subject)
  end

  def overdue(receipts)
    @receipts = receipts
    mail(to: SHOP_INBOX, subject: "Fiskalizacija: #{receipts.size} računa čeka potvrdu Porezne uprave")
  end
end
