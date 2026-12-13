require "prawn"
require "prawn-svg"
require "rqrcode"

module Fiscal
  # The receipt the customer gets by email, as a PDF, in the shop's look: logo and
  # wordmark up top, the purchase in the middle, the fiscal data (QR, ZKI, JIR) in
  # its own panel and the obrt's legal details in small print at the bottom.
  class ReceiptPdf
    FONT_DIR = Rails.root.join("vendor/fonts")
    LOGO = Rails.root.join("vendor/brand/lunababy-logo.svg")
    VAT_NOTE = {
      "hr" => "Obveznik nije u sustavu PDV-a. PDV nije obračunat temeljem čl. 90. st. 1. Zakona o PDV-u.",
      "en" => "The seller is not in the VAT system. No VAT charged under Art. 90(1) of the Croatian VAT Act."
    }.freeze

    # The site's palette (src/app/globals.css).
    INK = "3D3D4E"
    MID = "5C5C6E"
    SOFT = "6A6A7A"
    TEAL = "356B75"
    TEAL_LIGHT = "D4EAEE"
    TEAL_PALE = "EDF6F8"
    CREAM = "FBF9F6"
    LINE = "E7E3DD"
    SALE = "B4474F"
    BLUSH = "FBF0ED"

    FOOTER_HEIGHT = 58

    def initialize(receipt, locale: nil)
      @receipt = receipt
      @order = receipt.order
      @locale = (locale || @order.language || "hr").to_s == "en" ? "en" : "hr"
    end

    def filename
      "racun-#{@receipt.number.tr('/', '-')}.pdf"
    end

    def render
      pdf = Prawn::Document.new(page_size: "A4", margin: [ 44, 50, 44 + FOOTER_HEIGHT + 16, 50 ],
                                info: { Title: title, Author: "LunaBaby", Producer: "LunaBaby" })
      fonts(pdf)
      header(pdf)
      storno_banner(pdf) if @receipt.storno_kind?
      details(pdf)
      items(pdf)
      totals(pdf)
      fiscal_panel(pdf)
      footer(pdf)
      pdf.render
    end

    private

    def t(hr, en) = @locale == "en" ? en : hr
    def money(cents) = "#{Format.amount(cents).tr('.', ',')} €"
    def sign = @receipt.storno_kind? ? -1 : 1
    def width(pdf) = pdf.bounds.width

    def title
      if @receipt.storno_kind?
        "#{t('Storno računa', 'Cancellation of receipt')} #{@receipt.original_receipt.number}"
      else
        "#{t('Račun', 'Receipt')} #{@receipt.number}"
      end
    end

    def fonts(pdf)
      pdf.font_families.update(
        "Quicksand" => { normal: FONT_DIR.join("Quicksand-Medium.ttf").to_s, bold: FONT_DIR.join("Quicksand-Bold.ttf").to_s },
        "Playfair" => { normal: FONT_DIR.join("PlayfairDisplay-SemiBold.ttf").to_s },
        # For characters the brand fonts lack (a customer's name in another script).
        "DejaVu" => { normal: FONT_DIR.join("DejaVuSans.ttf").to_s, bold: FONT_DIR.join("DejaVuSans-Bold.ttf").to_s }
      )
      pdf.fallback_fonts([ "DejaVu" ])
      pdf.font("Quicksand", size: 9.5)
      pdf.fill_color INK
    end

    # Draws text in a box and returns the height it took. Prawn's text boxes take
    # the document's current font and fill colour, so both are set around the call.
    def write(pdf, text, at:, width:, color: INK, font: "Quicksand", size: 9.5, **options)
      height = 0
      pdf.font(font) do
        pdf.fill_color color
        box = Prawn::Text::Box.new(text.to_s, document: pdf, at: at, width: width, size: size, **options)
        box.render
        height = box.height
      end
      pdf.fill_color INK
      height
    end

    # Small, uppercase, spaced-out label above a value.
    def label(pdf, text, at:, width:, align: :left, color: SOFT)
      write(pdf, text.upcase, at: at, width: width, size: 6.8, style: :bold, color: color,
                              character_spacing: 0.9, align: align)
    end

    def header(pdf)
      top = pdf.cursor
      write(pdf, "LunaBaby", at: [ 48, top + 2 ], width: 220, font: "Playfair", size: 25)
      pdf.svg File.read(LOGO), at: [ -4, top + 4 ], width: 46, enable_web_requests: false
      write(pdf, t("Pažljivo složeni paketi za bebe", "Thoughtfully put-together baby bundles"),
            at: [ 49, top - 34 ], width: 240, size: 8.5, color: SOFT)

      right = 230
      x = width(pdf) - right
      if @receipt.storno_kind?
        label(pdf, t("Storno račun", "Cancellation receipt"), at: [ x, top - 1 ], width: right, align: :right, color: SALE)
      else
        label(pdf, t("Račun br.", "Receipt No."), at: [ x, top - 1 ], width: right, align: :right, color: TEAL)
      end
      write(pdf, @receipt.number, at: [ x, top - 13 ], width: right, align: :right, size: 20, style: :bold)

      pdf.move_cursor_to top - 56
      pdf.stroke_color TEAL_LIGHT
      pdf.line_width 1.2
      pdf.stroke_horizontal_rule
      pdf.move_down 22
    end

    def storno_banner(pdf)
      original = @receipt.original_receipt
      date = Format.local(original.issued_at)
      text = t("Ovim računom stornira se račun br. #{original.number} od #{date.strftime('%d.%m.%Y.')}",
               "This receipt cancels receipt No. #{original.number} of #{date.strftime('%d.%m.%Y')}")
      top = pdf.cursor
      pdf.fill_color BLUSH
      pdf.fill_rounded_rectangle [ 0, top ], width(pdf), 30, 6
      write(pdf, text, at: [ 14, top - 10 ], width: width(pdf) - 28, size: 9, style: :bold, color: SALE)
      pdf.move_down 30 + 20
    end

    def details(pdf)
      cells = [
        [ t("Narudžba", "Order"), @order.order_number ],
        [ t("Datum i vrijeme", "Date and time"), Format.local(@receipt.issued_at).strftime("%d.%m.%Y. %H:%M:%S") ],
        [ t("Način plaćanja", "Payment method"), @receipt.payment_label(@locale) ],
        [ t("Kupac", "Customer"), @order.customer_name ],
        [ t("Dostava", "Delivery"), delivery_text ],
        [ t("Operater", "Operator"), "web" ]
      ]
      column = (width(pdf) - 2 * 20) / 3.0
      cells.each_slice(3) do |row|
        top = pdf.cursor
        heights = row.each_with_index.map do |(name, value), i|
          x = i * (column + 20)
          label(pdf, name, at: [ x, top ], width: column)
          12 + write(pdf, value, at: [ x, top - 12 ], width: column)
        end
        pdf.move_cursor_to top - heights.max - 14
      end
      pdf.move_down 12
    end

    def delivery_text
      sm = @order.shipping_method
      name = @locale == "en" ? sm.name_en : sm.name_hr
      @order.pickup_point? ? "#{name} · #{@order.pickup_point_name}" : name
    end

    def columns(pdf)
      qty = 44
      price = 82
      amount = 82
      [ width(pdf) - qty - price - amount, qty, price, amount ]
    end

    def items(pdf)
      widths = columns(pdf)
      top = pdf.cursor
      pdf.fill_color TEAL_PALE
      pdf.fill_rounded_rectangle [ 0, top ], width(pdf), 24, 5
      [ t("Opis", "Description"), t("Kol.", "Qty"), t("Cijena", "Price"), t("Iznos", "Amount") ].each_with_index do |name, i|
        x = widths.first(i).sum + (i.zero? ? 12 : 0)
        label(pdf, name, at: [ x, top - 9 ], width: widths[i] - 12, align: i.zero? ? :left : :right, color: TEAL)
      end
      pdf.move_cursor_to top - 24

      @order.order_items.each do |item|
        row(pdf, widths, [ item.bundle_name, (sign * item.quantity).to_s, money(item.unit_price), money(sign * item.line_total) ])
      end
      pdf.move_down 16
    end

    def row(pdf, widths, cells)
      pdf.start_new_page if pdf.cursor < 40
      top = pdf.cursor - 10
      heights = cells.each_with_index.map do |cell, i|
        x = widths.first(i).sum + (i.zero? ? 12 : 0)
        write(pdf, cell, at: [ x, top ], width: widths[i] - 12, color: i.zero? ? INK : MID, align: i.zero? ? :left : :right)
      end
      pdf.move_cursor_to top - heights.max - 10
      pdf.stroke_color LINE
      pdf.line_width 0.6
      pdf.stroke_horizontal_rule
    end

    def totals(pdf)
      box = 250
      pdf.start_new_page if pdf.cursor < 120
      x = width(pdf) - box
      top = pdf.cursor

      unless @receipt.storno_kind?
        write(pdf, t("Hvala što ste odabrali LunaBaby.", "Thank you for choosing LunaBaby."),
              at: [ 0, top + 1 ], width: x - 30, font: "Playfair", size: 13, color: TEAL)
      end
      write(pdf, t("Pitanja o narudžbi? Pišite nam na info@lunababy.eu.",
                   "Questions about your order? Write to info@lunababy.eu."),
            at: [ 0, @receipt.storno_kind? ? top : top - 20 ], width: x - 30, size: 8.5, color: SOFT)

      lines = [ [ t("Međuzbroj", "Subtotal"), money(sign * @order.subtotal) ] ]
      lines << [ t("Popust", "Discount"), money(-sign * @order.discount_amount) ] if @order.discount_amount.positive?
      lines << [ t("Dostava", "Delivery"), money(sign * @order.shipping_cost) ]
      y = top
      lines.each do |name, value|
        write(pdf, name, at: [ x + 12, y ], width: box / 2, color: MID)
        write(pdf, value, at: [ x + box / 2, y ], width: box / 2 - 12, align: :right)
        y -= 19
      end

      y -= 5
      pdf.fill_color TEAL_PALE
      pdf.fill_rounded_rectangle [ x, y ], box, 40, 6
      label(pdf, t("Ukupno", "Total"), at: [ x + 12, y - 16 ], width: 100, color: TEAL)
      write(pdf, money(@receipt.total), at: [ x + 100, y - 10 ], width: box - 112, align: :right,
                                        size: 17, style: :bold)
      pdf.move_cursor_to y - 40 - 28
    end

    def fiscal_panel(pdf)
      height = 104
      pdf.start_new_page if pdf.cursor < height
      top = pdf.cursor
      pdf.fill_color CREAM
      pdf.stroke_color LINE
      pdf.line_width 0.8
      pdf.fill_and_stroke_rounded_rectangle [ 0, top ], width(pdf), height, 8

      size = qr(pdf, @receipt.verification_url, at: [ 10, top - 10 ])
      x = 10 + size + 16
      w = width(pdf) - x - 16
      label(pdf, "JIR", at: [ x, top - 16 ], width: w)
      jir = @receipt.jir.presence || t("bit će naknadno potvrđen od Porezne uprave", "to be confirmed by the Tax Administration")
      write(pdf, jir, at: [ x, top - 27 ], width: w, size: 9)
      label(pdf, "ZKI", at: [ x, top - 45 ], width: w)
      write(pdf, @receipt.zki, at: [ x, top - 56 ], width: w, size: 9)
      write(pdf, t("Skenirajte QR kod kako biste provjerili račun na stranici Porezne uprave.",
                   "Scan the QR code to check this receipt with the Croatian Tax Administration."),
            at: [ x, top - 77 ], width: w, size: 8, color: SOFT)
      pdf.move_cursor_to top - height
    end

    # Draws the QR code with its top-left corner at `at`: the symbol 2.2 cm wide (the
    # rules ask for at least 2 x 2 cm) on a white square with a 4-module quiet zone.
    # Returns the size of the white square.
    def qr(pdf, url, at:)
      modules = RQRCode::QRCode.new(url, level: :m).modules
      cell = (2.2 * 28.3465) / modules.size
      quiet = 4 * cell
      size = modules.size * cell + 2 * quiet
      left, top = at
      pdf.fill_color "FFFFFF"
      pdf.fill_rounded_rectangle [ left, top ], size, size, 4
      pdf.fill_color "000000"
      modules.each_with_index do |row, y|
        row.each_with_index do |dark, x|
          pdf.fill_rectangle([ left + quiet + x * cell, top - quiet - y * cell ], cell, cell) if dark
        end
      end
      pdf.fill_color INK
      size
    end

    # The obrt's legal details, in small print at the bottom of every page. Drawn
    # last: the repeater stamps it onto every page the body ended up using.
    def footer(pdf)
      seller = [ Config.seller_name, Config.seller_address, "OIB #{@receipt.seller_oib}" ].join("  ·  ")
      note = t("Račun je izdan elektronički i valjan je bez potpisa i pečata.",
               "This receipt was issued electronically and is valid without a signature or stamp.")
      pdf.repeat(:all) do
        pdf.bounding_box([ 0, -16 ], width: pdf.bounds.width, height: FOOTER_HEIGHT) do
          pdf.stroke_color LINE
          pdf.line_width 0.6
          pdf.stroke_horizontal_rule
          pdf.move_down 9
          pdf.fill_color SOFT
          [ seller, VAT_NOTE.fetch(@locale), "#{note}  ·  lunababy.eu  ·  info@lunababy.eu" ].each do |line|
            pdf.text line, size: 7, align: :center, leading: 1
          end
          pdf.fill_color INK
        end
      end
      return if pdf.page_count == 1

      pdf.fill_color SOFT
      pdf.number_pages "#{t('Račun', 'Receipt')} #{@receipt.number}  ·  <page>/<total>",
                       at: [ 0, -16 - 44 ], width: pdf.bounds.width, align: :center, size: 7
      pdf.fill_color INK
    end
  end
end
