module Pakirko
  # Turns an order into Pakirko's "create sales order" request.
  #
  # The locker, payment method and cash to collect go into meta_data (see
  # #meta_data), under the keys Pakirko enabled for us. Pakirko silently drops
  # any other field it does not know (carrier...), so everything the packer
  # needs is also written out in three free-text fields, in Croatian:
  #
  #   order remark (max 255)        delivery method, cash to collect, start of the customer's note
  #   address_line_2 (max 255)      the recipient's name (the address has no name field), company,
  #                                 or for BOX NOW the locker id and name
  #   shipping address remark (500) recipient and contact, locker details, the full customer note
  #   line remark (max 255)         the box name as the customer saw it
  #
  # A BOX NOW parcel goes to the locker, so the shipping address is the
  # locker's; the customer's own address goes in as the billing address.
  class OrderPayload
    ORDER_REMARK_MAX = 255
    ADDRESS_REMARK_MAX = 500
    LINE_MAX = 255
    LOCKER_ADDRESS = /\A(?<street>.+?),\s*(?<postal>\d{5})\s+(?<city>.+)\z/

    def initialize(order)
      @order = order
    end

    def to_h
      {
        ext_reference: @order.order_number,
        remark: order_remark,
        customer: customer,
        shipping_address: shipping_address,
        billing_address: billing_address,
        lines: lines
      }
    end

    # The boxes whose Pakirko SKU is not set yet; the order cannot be sent until they have one.
    def missing_skus
      @order.order_items.map(&:bundle).compact.uniq.select { |bundle| bundle.warehouse_sku.blank? }
    end

    # Structured values for Pakirko's meta_data, under Pakirko's key names. The
    # sender passes only the keys enabled for us (Pakirko::MetaData). Pakirko
    # also enabled glsDeliveryPointId, which we do not need: no GLS delivery.
    # Types and paymentMethod values are Pakirko's, see agent_docs/pakirko.md.
    def meta_data
      {
        "boxNowLocationId" => (Integer(@order.pickup_point_id, 10, exception: false) if boxnow?),
        "paymentMethod" => cod? ? "cod" : "stripe",
        "codAmount" => ((@order.total / 100.0).round(2) if cod?) # euros, a number like unit_price
      }.compact
    end

    private

    def boxnow? = @order.pickup_point? && @order.pickup_point_provider == "boxnow"
    def cod? = @order.pay_by_cash_on_delivery?
    def recipient = [ @order.shipping_first_name, @order.shipping_last_name ].compact_blank.join(" ").presence || @order.customer_name
    def euros(cents) = format("%.2f", cents / 100.0).tr(".", ",")

    def delivery_label
      if boxnow?
        "BOX NOW paketomat #{@order.pickup_point_id}"
      elsif cod?
        "DPD POUZEĆE"
      else
        "DPD"
      end
    end

    def order_remark
      parts = [ delivery_label ]
      parts << (cod? ? "NAPLATITI POUZEĆEM: #{euros(@order.total)} EUR" : "PLAĆENO ONLINE, ne naplaćivati")
      text = parts.join(" | ")
      note = @order.note.to_s.squish
      text = "#{text} | Napomena: #{note}" if note.present?
      truncate(text, ORDER_REMARK_MAX)
    end

    def customer
      {
        ext_reference: @order.user_id ? "user-#{@order.user_id}" : "email-#{@order.customer_email.downcase}",
        name: truncate(@order.customer_name.presence || recipient, LINE_MAX),
        email: @order.customer_email,
        phone: @order.shipping_phone.presence
      }.compact
    end

    def shipping_address
      boxnow? ? locker_address : home_address.merge(remark: address_remark)
    end

    def billing_address
      home_address
    end

    def home_address
      {
        country_code: "HR",
        city: @order.shipping_city,
        postal_code: @order.shipping_postal_code,
        address_line_1: @order.shipping_street,
        address_line_2: truncate([ "n/p #{recipient}", @order.shipping_company.presence ].compact.join(", "), LINE_MAX)
      }
    end

    # The locker's own address when we can read it ("Street 1, 10000 City"),
    # otherwise the customer's, with the locker spelled out in line 2 and the remark.
    def locker_address
      parsed = LOCKER_ADDRESS.match(@order.pickup_point_address.to_s.strip)
      base = if parsed
        { country_code: "HR", city: parsed[:city], postal_code: parsed[:postal], address_line_1: parsed[:street] }
      else
        home_address.except(:address_line_2)
      end
      base.merge(
        address_line_2: truncate("BOX NOW #{@order.pickup_point_id}: #{@order.pickup_point_name}", LINE_MAX),
        remark: address_remark
      )
    end

    def address_remark
      lines = []
      if boxnow?
        lines << "BOX NOW paketomat ID #{@order.pickup_point_id}: #{@order.pickup_point_name}" \
                 "#{", #{@order.pickup_point_address}" if @order.pickup_point_address.present?}."
      end
      contact = [ "Primatelj: #{recipient}", ("tel. #{@order.shipping_phone}" if @order.shipping_phone.present?),
                  @order.customer_email ].compact.join(", ")
      lines << "#{contact}."
      lines << "Pouzeće: naplatiti #{euros(@order.total)} EUR." if cod?
      note = @order.note.to_s.squish
      lines << "Napomena kupca: #{note}" if note.present?
      truncate(lines.join(" "), ADDRESS_REMARK_MAX)
    end

    def lines
      @order.order_items.map do |item|
        {
          sku: item.bundle.warehouse_sku,
          quantity_ordered: item.quantity,
          unit_price: (item.unit_price / 100.0).round(2),
          currency: "EUR",
          remark: truncate(item.bundle_name, LINE_MAX),
          ext_reference: item.id
        }
      end
    end

    def truncate(text, max)
      text = text.to_s
      text.length <= max ? text : "#{text[0, max - 1]}…"
    end
  end
end
