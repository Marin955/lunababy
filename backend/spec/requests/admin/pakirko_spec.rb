require "rails_helper"

RSpec.describe "Admin Pakirko controls", type: :request do
  let!(:admin) { create(:user, :admin) }
  let(:base) { "https://pakirko.test/api/merchant/v1" }

  def with_pakirko
    env = { "PAKIRKO_ENABLED" => "true", "PAKIRKO_BASE_URL" => base,
            "PAKIRKO_CLIENT_ID" => "client", "PAKIRKO_CLIENT_SECRET" => "secret" }
    previous = env.keys.index_with { |key| ENV[key] }
    env.each { |key, value| ENV[key] = value }
    Pakirko::Client.token = nil
    Pakirko::MetaData.reset!
    yield
  ensure
    previous.each { |key, value| value.nil? ? ENV.delete(key) : ENV[key] = value }
    Pakirko::Client.token = nil
    Pakirko::MetaData.reset!
  end

  it "saves a box's Pakirko SKU, clears it when blank and refuses a duplicate" do
    box = create(:bundle)
    other = create(:bundle, warehouse_sku: "LB-TAKEN")

    patch "/admin/bundles/#{box.id}", params: { warehouse_sku: " LB-BOX-1 " }, headers: auth_headers(admin)
    expect(response.parsed_body.dig("data", "warehouse_sku")).to eq("LB-BOX-1")

    patch "/admin/bundles/#{box.id}", params: { warehouse_sku: "" }, headers: auth_headers(admin)
    expect(box.reload.warehouse_sku).to be_nil

    patch "/admin/bundles/#{box.id}", params: { warehouse_sku: other.warehouse_sku }, headers: auth_headers(admin)
    expect(response).to have_http_status(:unprocessable_content)
  end

  it "sends an order to Pakirko from admin and returns it with the Pakirko id" do
    order = create(:order, :with_items, :confirmed, payment_status: :paid)
    order.order_items.first.bundle.update!(warehouse_sku: "LB-BOX-1")
    stub_request(:post, "#{base}/oauth/token").to_return(status: 200, body: { access_token: "tok", expires_in: 3600 }.to_json)
    stub_request(:get, "#{base}/meta-data/order").to_return(status: 200, body: { data: { type: "order", patterns: [], keys: [] } }.to_json)
    stub_request(:post, "#{base}/workflows/2/orders").to_return(status: 201, body: { data: { id: 7001, state: { name: "New" } } }.to_json)

    with_pakirko { post "/admin/orders/#{order.order_number}/warehouse_submit", headers: auth_headers(admin) }

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body.dig("data", "warehouse_order_id")).to eq(7001)
  end

  it "says so when Pakirko is not configured" do
    order = create(:order, :with_items, :confirmed, payment_status: :paid)
    post "/admin/orders/#{order.order_number}/warehouse_submit", headers: auth_headers(admin)
    expect(response).to have_http_status(:service_unavailable)
  end
end
