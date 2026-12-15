class OrderMailer < ApplicationMailer
  SHOP_INBOX = ENV.fetch("CONTACT_EMAIL", "info@lunababy.eu")

  helper_method :money_hr

  # Tells the shop about a new order. Always in Croatian; a reply goes to the customer.
  def new_order(order)
    @order = order
    @admin_url = "#{StripeCheckout.frontend_url}/hr/admin/orders/#{order.order_number}/"
    payment = order.pay_by_cash_on_delivery? ? "pouzeće" : "plaćeno"
    mail(to: SHOP_INBOX, reply_to: order.customer_email, subject: "Nova narudžba #{order.order_number} – #{money_hr(order.total)} (#{payment})")
  end

  def confirmation(order)
    @order = order
    @locale = order.language || "hr"
    subject = @locale == "en" ? "Order Confirmation #{order.order_number}" : "Potvrda narudžbe #{order.order_number}"
    mail(to: order.customer_email, subject: subject)
  end

  def status_update(order)
    @order = order
    @locale = order.language || "hr"
    status_label = I18n.t("order_status.#{order.status}", locale: @locale, default: order.status.humanize)
    subject = @locale == "en" ? "Order #{order.order_number} - #{status_label}" : "Narudžba #{order.order_number} - #{status_label}"
    mail(to: order.customer_email, subject: subject)
  end

  def shipped(order)
    @order = order
    @shipment = order.shipment
    @locale = order.language || "hr"
    subject = @locale == "en" ? "Your order #{order.order_number} has been shipped!" : "Vaša narudžba #{order.order_number} je poslana!"
    mail(to: order.customer_email, subject: subject)
  end

  private

  def money_hr(cents)
    ActiveSupport::NumberHelper.number_to_currency(cents / 100.0, unit: "€", separator: ",", delimiter: ".", format: "%n %u")
  end
end
