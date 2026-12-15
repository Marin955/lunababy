require "rails_helper"

RSpec.describe OrderMailer do
  it "sends from noreply@ with replies going to the shop inbox" do
    mail = described_class.confirmation(create(:order))

    expect(mail.from).to eq([ "noreply@lunababy.eu" ])
    expect(mail.reply_to).to eq([ "info@lunababy.eu" ])
  end

  describe "#new_order" do
    let(:order) do
      create(:order, :with_items, language: :en, customer_email: "ana@example.com", shipping_phone: "+385911111111",
                                  note: "Nazvati <b>prije</b> dostave", total: 2650, discount_amount: 600,
                                  promo_code: create(:promo_code, code: "TEST20"))
    end
    let(:mail) { described_class.new_order(order) }
    let(:body) { mail.body.decoded.force_encoding("UTF-8") }

    it "goes to the shop, with replies going to the customer" do
      expect(mail.to).to eq([ "info@lunababy.eu" ])
      expect(mail.reply_to).to eq([ "ana@example.com" ])
      expect(mail.subject).to eq("Nova narudžba #{order.order_number} – 26,50 € (plaćeno)")
    end

    it "has what is needed to pack and send the order, in Croatian" do
      order.order_items.first.bundle.update!(warehouse_sku: "LB-001")

      expect(body).to include("LB-001", "TEST20", "Ilica 1", "+385911111111", "Plaćeno online")
      expect(body).to include("/hr/admin/orders/#{order.order_number}/")
    end

    it "shows the customer's note as plain text" do
      expect(body).to include("Nazvati &lt;b&gt;prije&lt;/b&gt; dostave")
    end

    it "shows the parcel locker with its id" do
      order.update!(pickup_point_provider: "boxnow", pickup_point_id: "9743", pickup_point_name: "Okučanska ul.",
                    pickup_point_address: "Okučanska ul. 27, 10040 Zagreb")

      expect(body).to include("BOX NOW paketomat 9743", "Okučanska ul. 27")
    end
  end
end
