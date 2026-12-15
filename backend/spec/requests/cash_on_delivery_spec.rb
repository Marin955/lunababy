require "rails_helper"

RSpec.describe "Cash on delivery (pouzeće)", type: :request do
  include ActiveJob::TestHelper

  let!(:cod) { create(:shipping_method, :cash_on_delivery, price: 350) }
  let!(:admin) { create(:user, :admin) }
  let!(:bundle) { create(:bundle, :with_items, price: 3990) }
  let(:product) { bundle.bundle_items.first.product }

  let(:order_params) do
    {
      customer_email: "buyer@example.com",
      customer_name: "Ana Horvat",
      shipping_method_id: cod.id,
      language: "hr",
      terms_accepted: true,
      shipping_address: { first_name: "Ana", last_name: "Horvat", street: "Ilica 1", city: "Zagreb", postal_code: "10000",
                          phone: "+385911234567" },
      items: [ { bundle_id: bundle.id, quantity: 1 } ]
    }
  end

  def place_order
    post "/api/v1/orders", params: order_params
    Order.find_by!(order_number: response.parsed_body.dig("data", "order_number"))
  end

  it "confirms the order without sending the customer to Stripe" do
    order = place_order

    expect(response).to have_http_status(:created)
    expect(response.parsed_body["checkout_url"]).to be_nil
    expect(response.parsed_body.dig("data", "payment_method")).to eq("cash_on_delivery")
    expect(order).to be_confirmed
    expect(order).to be_payment_unpaid
    expect(order).to be_pay_by_cash_on_delivery
    expect(Stripe::Checkout::Session).not_to have_received(:create)
  end

  it "holds the stock like any other order" do
    expect { place_order }.to change { product.reload.stock_quantity }.by(-bundle.bundle_items.first.quantity)
  end

  it "emails the confirmation straight away, with the amount to pay the courier" do
    perform_enqueued_jobs { place_order }

    mail = ActionMailer::Base.deliveries.find { |m| m.to.include?("buyer@example.com") }
    expect(mail).to be_present
    body = mail.html_part ? mail.html_part.body.decoded : mail.body.decoded
    expect(body).to include("pouzećem")
    expect(body).to include("43,40").or include("43.40")
  end

  it "tells the shop about the order straight away" do
    perform_enqueued_jobs { place_order }

    alert = ActionMailer::Base.deliveries.find { |m| m.to == [ "info@lunababy.eu" ] }
    expect(alert.subject).to end_with("43,40 € (pouzeće)")
    expect(alert.body.decoded.force_encoding("UTF-8")).to include("kurir naplaćuje")
  end

  it "records the payment when the admin marks the order delivered" do
    order = place_order
    %w[processing shipped delivered].each do |status|
      patch "/admin/orders/#{order.order_number}/status", params: { status: status }, headers: auth_headers(admin)
      expect(response).to have_http_status(:ok)
    end

    order.reload
    expect(order).to be_delivered
    expect(order).to be_payment_paid
    expect(order.paid_at).to be_present
  end

  it "keeps card orders on Stripe" do
    card = create(:shipping_method, slug: "dpd-standard")
    post "/api/v1/orders", params: order_params.merge(shipping_method_id: card.id)

    expect(response.parsed_body["checkout_url"]).to start_with("https://checkout.stripe.com/")
    expect(response.parsed_body.dig("data", "payment_method")).to eq("card")
  end

  it "lists the cash-on-delivery flag with the shipping methods" do
    get "/api/v1/shipping_methods"

    method = response.parsed_body["data"].find { |m| m["slug"] == "dpd-cod" }
    expect(method["cash_on_delivery"]).to be(true)
  end
end
