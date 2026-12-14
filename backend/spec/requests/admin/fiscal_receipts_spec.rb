require "rails_helper"

RSpec.describe "Admin fiscal receipts", :fiscal, type: :request do
  include ActiveJob::TestHelper

  let!(:admin) { create(:user, :admin) }
  let(:order) { create(:order, :with_items, :confirmed, payment_status: :paid, total: 3340) }
  let(:cis) { Fiscal::Config::ENDPOINTS["test"] }

  before { stub_request(:post, cis).to_return(status: 200, body: cis_success) }

  it "lists the order's receipts" do
    receipt = Fiscal::Issuer.sale!(order, payment_code: "K")
    get "/admin/orders/#{order.order_number}", headers: auth_headers(admin)

    expect(response.parsed_body.dig("data", "fiscal_receipts", 0, "number")).to eq(receipt.number)
  end

  it "downloads a receipt as a PDF" do
    receipt = Fiscal::Issuer.sale!(order, payment_code: "K")
    get "/admin/orders/#{order.order_number}/receipts/#{receipt.id}", headers: auth_headers(admin)

    expect(response.media_type).to eq("application/pdf")
    expect(response.body).to start_with("%PDF")
  end

  it "issues and emails a storno receipt" do
    sale = Fiscal::Issuer.sale!(order, payment_code: "K")
    perform_enqueued_jobs { post "/admin/orders/#{order.order_number}/storno_receipt", headers: auth_headers(admin) }

    expect(response).to have_http_status(:accepted)
    storno = sale.reload.storno
    expect(storno.total).to eq(-3340)
    expect(storno).to be_fiscalized
    expect(ActionMailer::Base.deliveries.last.subject).to include("Storno")
  end

  it "refuses a storno when there is no receipt" do
    post "/admin/orders/#{order.order_number}/storno_receipt", headers: auth_headers(admin)
    expect(response).to have_http_status(:unprocessable_entity)
  end

  it "issues the receipt when a cash-on-delivery order is delivered" do
    cod = create(:order, :with_items, status: :shipped, payment_method: :cash_on_delivery, payment_status: :unpaid, total: 3340)
    perform_enqueued_jobs do
      patch "/admin/orders/#{cod.order_number}/status", params: { status: "delivered" }, headers: auth_headers(admin)
    end

    receipt = cod.reload.sale_receipt
    expect(receipt.payment_code).to eq("G")
    expect(receipt).to be_fiscalized
  end
end
