require "rails_helper"

RSpec.describe Bundle, "#reference_price" do
  let(:bundle) { create(:bundle, price: 5000) }

  def history(*rows)
    bundle.price_changes.delete_all
    rows.each { |price, at| bundle.price_changes.create!(price: price, created_at: Time.find_zone("Europe/Zagreb").parse(at)) }
  end

  it "records a price change whenever the price changes" do
    expect { bundle.update!(price: 4500) }.to change { bundle.price_changes.count }.by(1)
    expect { bundle.update!(name_en: "Renamed") }.not_to change { bundle.price_changes.count }
  end

  it "returns the price in effect on 16 November 2026, not earlier or later ones" do
    history([ 3000, "2026-11-01 10:00" ], [ 4500, "2026-11-12 10:00" ], [ 4390, "2026-12-16 10:00" ])

    expect(bundle.reference_price).to eq(4500)
  end

  it "counts a change made late on the day itself, in Croatian time" do
    history([ 4500, "2026-11-12 10:00" ], [ 4700, "2026-11-16 23:30" ], [ 4900, "2026-11-17 00:30" ])

    expect(bundle.reference_price).to eq(4700)
  end

  it "is nil for a bundle added after that day" do
    history([ 4390, "2026-11-20 10:00" ])

    expect(bundle.reference_price).to be_nil
  end

  it "is exposed on the bundle detail endpoint", type: :request do
    history([ 4500, "2026-11-12 10:00" ])

    get "/api/v1/bundles/#{bundle.slug}", params: { locale: "hr" }

    expect(response.parsed_body.dig("data", "reference_price")).to eq(4500)
  end
end
