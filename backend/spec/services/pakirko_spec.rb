require "rails_helper"

RSpec.describe "Pakirko warehouse integration" do
  let(:base) { "https://pakirko.test/api/merchant/v1" }
  let(:env) do
    { "PAKIRKO_ENABLED" => "true", "PAKIRKO_BASE_URL" => base,
      "PAKIRKO_CLIENT_ID" => "client", "PAKIRKO_CLIENT_SECRET" => "secret" }
  end

  around do |example|
    previous = env.keys.index_with { |key| ENV[key] }
    env.each { |key, value| ENV[key] = value }
    Pakirko::Client.token = nil
    Pakirko::MetaData.reset!
    example.run
  ensure
    previous.each { |key, value| value.nil? ? ENV.delete(key) : ENV[key] = value }
    Pakirko::Client.token = nil
    Pakirko::MetaData.reset!
  end

  before do
    stub_request(:post, "#{base}/oauth/token")
      .to_return(status: 200, headers: { "Content-Type" => "application/json" },
                 body: { access_token: "tok", expires_in: 3600 }.to_json)
    # No meta keys enabled unless a test says otherwise.
    stub_request(:get, "#{base}/meta-data/order")
      .to_return(status: 200, body: { data: { type: "order", patterns: [], keys: [] } }.to_json)
  end

  def pakirko_order(id: 7001, state: "New", editable: nil, transitions: [])
    editable = state == "New" if editable.nil?
    { data: { id: id, ext_reference: "x", state: { id: 9, name: state },
              is_editable: editable, available_transitions: transitions } }.to_json
  end

  def order_with_box(sku: "LB-BOX-1", **attrs)
    order = create(:order, :with_items, **{ status: :confirmed, payment_status: :paid }.merge(attrs))
    order.order_items.first.bundle.update!(warehouse_sku: sku)
    order.reload
  end

  describe Pakirko::OrderPayload do
    it "puts the box SKU, quantity and price on the line" do
      order = order_with_box
      line = described_class.new(order).to_h[:lines].first

      expect(line).to include(sku: "LB-BOX-1", quantity_ordered: 1, currency: "EUR", remark: order.order_items.first.bundle_name)
      expect(line[:unit_price]).to eq(order.order_items.first.unit_price / 100.0)
    end

    it "tells the warehouse a card order is paid, with the recipient and note in the address" do
      order = order_with_box(note: "Ostavite kod susjeda", shipping_phone: "+385911234567")
      payload = described_class.new(order).to_h

      expect(payload[:ext_reference]).to eq(order.order_number)
      expect(payload[:remark]).to eq("DPD | PLAĆENO ONLINE, ne naplaćivati | Napomena: Ostavite kod susjeda")
      expect(payload[:shipping_address]).to include(address_line_1: "Ilica 1", postal_code: "10000", city: "Zagreb",
                                                    address_line_2: "n/p John Doe")
      expect(payload[:shipping_address][:remark]).to include("Primatelj: John Doe, tel. +385911234567", "Napomena kupca: Ostavite kod susjeda")
      expect(payload[:customer]).to include(name: "John Doe", email: "customer@example.com", phone: "+385911234567")
    end

    it "states the cash to collect for cash on delivery" do
      cod = create(:shipping_method, :cash_on_delivery)
      order = order_with_box(shipping_method: cod, payment_method: :cash_on_delivery, payment_status: :unpaid, total: 4840)
      payload = described_class.new(order).to_h

      expect(payload[:remark]).to eq("DPD POUZEĆE | NAPLATITI POUZEĆEM: 48,40 EUR")
      expect(payload[:shipping_address][:remark]).to include("Pouzeće: naplatiti 48,40 EUR.")
    end

    it "ships a BOX NOW order to the locker and bills the customer's address" do
      locker = create(:shipping_method, :pickup)
      order = order_with_box(shipping_method: locker, pickup_point_provider: "boxnow", pickup_point_id: "9328",
                             pickup_point_name: "BOX NOW Zagreb - Importanne Galleria",
                             pickup_point_address: "Trg Drage Iblera 10, 10000 Zagreb")
      payload = described_class.new(order).to_h

      expect(payload[:remark]).to start_with("BOX NOW paketomat 9328 | PLAĆENO ONLINE")
      expect(payload[:shipping_address]).to include(address_line_1: "Trg Drage Iblera 10", postal_code: "10000", city: "Zagreb",
                                                    address_line_2: "BOX NOW 9328: BOX NOW Zagreb - Importanne Galleria")
      expect(payload[:shipping_address][:remark]).to start_with("BOX NOW paketomat ID 9328: BOX NOW Zagreb - Importanne Galleria")
      expect(payload[:billing_address]).to include(address_line_1: "Ilica 1")
    end

    it "keeps the texts within Pakirko's limits" do
      order = order_with_box(note: "x" * 900)
      payload = described_class.new(order).to_h

      expect(payload[:remark].length).to eq(255)
      expect(payload[:remark]).to end_with("…")
      expect(payload[:shipping_address][:remark].length).to eq(500)
    end
  end

  describe Pakirko::OrderSync do
    it "sends a paid order and remembers Pakirko's id" do
      order = order_with_box
      create_call = stub_request(:post, "#{base}/workflows/2/orders")
                    .with(headers: { "Authorization" => "Bearer tok" }, body: hash_including("ext_reference" => order.order_number))
                    .to_return(status: 201, body: pakirko_order)

      expect(described_class.submit!(order)).to be(true)
      expect(create_call).to have_been_made.once
      expect(order.reload).to have_attributes(warehouse_order_id: 7001, warehouse_state: "New", warehouse_error: nil)

      described_class.submit!(order)
      expect(create_call).to have_been_made.once
    end

    # What GET /meta-data/order answers for our live client: patterns are what we
    # may send, keys only what earlier orders already have.
    def enable_meta(patterns = %w[shippingMethod boxNowLocationId paymentMethod codAmount])
      stub_request(:get, "#{base}/meta-data/order")
        .to_return(status: 200, body: { data: { type: "order", patterns: patterns, keys: [] } }.to_json)
    end

    def expect_sent_meta(order, meta)
      create_call = stub_request(:post, "#{base}/workflows/2/orders")
                    .with { |req| JSON.parse(req.body)["meta_data"] == meta }
                    .to_return(status: 201, body: pakirko_order)

      expect(described_class.submit!(order)).to be(true)
      expect(create_call).to have_been_made.once
    end

    it "sends BOX NOW, the locker id and the payment method as meta_data" do
      enable_meta
      order = order_with_box(shipping_method: create(:shipping_method, :pickup), pickup_point_provider: "boxnow",
                             pickup_point_id: "9328", pickup_point_name: "BOX NOW Zagreb - Importanne Galleria",
                             pickup_point_address: "Trg Drage Iblera 10, 10000 Zagreb")

      expect_sent_meta(order, "shippingMethod" => "box-now", "boxNowLocationId" => 9328, "paymentMethod" => "stripe")
    end

    it "leaves out a locker id that is not a number, which Pakirko does not take" do
      enable_meta
      order = order_with_box(shipping_method: create(:shipping_method, :pickup), pickup_point_provider: "boxnow",
                             pickup_point_id: "Importanne", pickup_point_name: "Importanne")

      expect_sent_meta(order, "shippingMethod" => "box-now", "paymentMethod" => "stripe")
    end

    it "sends DPD and the cash to collect as meta_data, in euros" do
      enable_meta
      order = order_with_box(shipping_method: create(:shipping_method, :cash_on_delivery), total: 4840,
                             payment_method: :cash_on_delivery, payment_status: :unpaid)

      expect_sent_meta(order, "shippingMethod" => "dpd", "paymentMethod" => "cod", "codAmount" => 48.4)
    end

    it "sends only the meta keys Pakirko allows, reading * as a wildcard" do
      enable_meta(%w[cod* payment])
      order = order_with_box(shipping_method: create(:shipping_method, :cash_on_delivery), total: 4840,
                             payment_method: :cash_on_delivery, payment_status: :unpaid)

      expect_sent_meta(order, "codAmount" => 48.4)
    end

    it "holds the order for the next sync when the allowed meta keys cannot be read" do
      order = order_with_box
      stub_request(:get, "#{base}/meta-data/order").to_return(status: 503, body: { message: "Down" }.to_json)

      expect(described_class.submit!(order)).to be(false)
      expect(order.reload).to have_attributes(warehouse_order_id: nil, warehouse_error: "Down")
      expect(WebMock).not_to have_requested(:post, "#{base}/workflows/2/orders")
    end

    it "sends no meta_data while Pakirko has no keys enabled for us" do
      order = order_with_box
      create_call = stub_request(:post, "#{base}/workflows/2/orders")
                    .with { |req| !JSON.parse(req.body).key?("meta_data") }
                    .to_return(status: 201, body: pakirko_order)

      expect(described_class.submit!(order)).to be(true)
      expect(create_call).to have_been_made.once
    end

    it "holds back an order whose box has no SKU and says which" do
      order = order_with_box(sku: nil)

      expect(described_class.submit!(order)).to be(false)
      expect(order.reload.warehouse_error).to include("Bez Pakirko SKU-a", order.order_items.first.bundle.name_hr)
      expect(WebMock).not_to have_requested(:post, "#{base}/workflows/2/orders")
    end

    it "does not send unpaid card orders" do
      order = order_with_box(payment_status: :unpaid)
      expect(described_class.submit!(order)).to be(false)
    end

    it "picks up the existing Pakirko order when the order number is already there" do
      order = order_with_box
      stub_request(:post, "#{base}/workflows/2/orders")
        .to_return(status: 422, body: { message: "taken", errors: { ext_reference: [ "The ext reference has already been taken." ] } }.to_json)
      stub_request(:get, "#{base}/orders").with(query: { ext_reference: order.order_number })
        .to_return(status: 200, body: { data: [ { id: 7002, state: { name: "Picking" } } ] }.to_json)

      expect(described_class.submit!(order)).to be(true)
      expect(order.reload).to have_attributes(warehouse_order_id: 7002, warehouse_state: "Picking")
    end

    it "records Pakirko's validation errors" do
      order = order_with_box
      stub_request(:post, "#{base}/workflows/2/orders")
        .to_return(status: 422, body: { message: "The selected lines.0.sku is invalid.", errors: { "lines.0.sku" => [ "The selected lines.0.sku is invalid." ] } }.to_json)

      expect(described_class.submit!(order)).to be(false)
      expect(order.reload.warehouse_error).to include("lines.0.sku")
      expect(order.warehouse_attempts).to eq(1)
    end

    it "moves the order forward as Pakirko reports progress, emailing once" do
      order = order_with_box(warehouse_order_id: 7001, warehouse_state: "New")
      stub_request(:get, "#{base}/orders/7001").to_return(status: 200, body: pakirko_order(state: "Dispatched"))

      expect { described_class.sync!(order) }.to have_enqueued_job(SendOrderStatusUpdateJob).once
      expect(order.reload.status).to eq("shipped")
      expect(order.order_status_transitions.pluck(:to_status)).to eq(%w[processing shipped])
      expect(order.order_status_transitions.pluck(:note).uniq).to eq([ "Pakirko: Dispatched" ])
    end

    it "records the cash and issues the receipt when a cash-on-delivery order is delivered" do
      cod = create(:shipping_method, :cash_on_delivery)
      order = order_with_box(shipping_method: cod, payment_method: :cash_on_delivery, payment_status: :unpaid,
                             status: :shipped, warehouse_order_id: 7001)
      stub_request(:get, "#{base}/orders/7001").to_return(status: 200, body: pakirko_order(state: "Delivered"))

      expect { described_class.sync!(order) }.to have_enqueued_job(IssueFiscalReceiptJob)
      expect(order.reload).to have_attributes(status: "delivered", payment_status: "paid")
    end

    it "never moves an order backwards" do
      order = order_with_box(status: :shipped, warehouse_order_id: 7001)
      stub_request(:get, "#{base}/orders/7001").to_return(status: 200, body: pakirko_order(state: "Packing"))

      described_class.sync!(order)
      expect(order.reload).to have_attributes(status: "shipped", warehouse_state: "Packing")
    end

    it "deletes a cancelled order that Pakirko has not started" do
      order = order_with_box(warehouse_order_id: 7001)
      stub_request(:get, "#{base}/orders/7001").to_return(status: 200, body: pakirko_order(state: "New"))
      delete_call = stub_request(:delete, "#{base}/orders/7001").to_return(status: 204)

      described_class.cancel!(order)
      expect(delete_call).to have_been_made
      expect(order.reload.warehouse_state).to eq("Obrisana (otkazano)")
    end

    it "flags a cancelled order that Pakirko is already packing" do
      order = order_with_box(warehouse_order_id: 7001)
      stub_request(:get, "#{base}/orders/7001").to_return(status: 200, body: pakirko_order(state: "Packing"))

      described_class.cancel!(order)
      expect(order.reload.warehouse_error).to include("Javite Pakirku")
      expect(WebMock).not_to have_requested(:delete, "#{base}/orders/7001")
    end

    it "cancels via a transition when Pakirko offers one, past the initial state" do
      order = order_with_box(warehouse_order_id: 7001, cancellation_reason: "Kupac se predomislio")
      transitions = [ { "id" => 42, "name" => "Cancel", "performable" => true,
                        "to_state" => { "name" => "Cancelled" }, "fields" => [] } ]
      stub_request(:get, "#{base}/orders/7001").to_return(status: 200, body: pakirko_order(state: "Packing", transitions: transitions))
      transition_call = stub_request(:post, "#{base}/orders/7001/transitions/42").to_return(status: 200, body: pakirko_order(state: "Cancelled"))

      described_class.cancel!(order)
      expect(transition_call).to have_been_made.once
      expect(order.reload.warehouse_state).to eq("Otkazana u Pakirku")
    end
  end

  describe "order flow" do
    it "queues the order for Pakirko when the card payment completes" do
      order = create(:order, :with_items)
      expect { OrderPayment.complete!(order, payment_intent_id: "pi_1") }.to have_enqueued_job(SubmitWarehouseOrderJob).with(order.id)
    end

    it "queues a cash-on-delivery order for Pakirko when it is placed" do
      cod = create(:shipping_method, :cash_on_delivery)
      order = create(:order, :with_items, shipping_method: cod, payment_method: :cash_on_delivery)
      expect { OrderPayment.confirm_cash_on_delivery!(order) }.to have_enqueued_job(SubmitWarehouseOrderJob).with(order.id)
    end
  end
end
