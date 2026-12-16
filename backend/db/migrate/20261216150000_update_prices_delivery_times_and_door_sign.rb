class UpdatePricesDeliveryTimesAndDoorSign < ActiveRecord::Migration[8.1]
  # 1. New box prices. The old ones stay in bundle_price_changes, which is where the
  #    product page's "Cijena na 16.11." comes from (Bundle#reference_price).
  # 2. DPD, BOX NOW and DPD pouzeće take 1-3 working days, not 1-2.
  # 3. Photo and description for the wooden door sign. It is handmade, so no brand.

  class MBundle < ActiveRecord::Base
    self.table_name = "bundles"
  end

  class MPriceChange < ActiveRecord::Base
    self.table_name = "bundle_price_changes"
    self.record_timestamps = false
  end

  class MShippingMethod < ActiveRecord::Base
    self.table_name = "shipping_methods"
  end

  class MProduct < ActiveRecord::Base
    self.table_name = "products"
  end

  PRICES = {
    "first-bites" => 4390,
    "sweet-dreams" => 3290,
    "first-bites-plus" => 10_500,
    "sweet-dreams-plus" => 11_500
  }.freeze

  DOOR_SIGN_SKU = "3"
  DOOR_SIGN = {
    image_path: "/images/products/baby-sleeping-sign.jpg",
    brand: nil,
    description_hr: "Drveni znak za vrata u obliku oblaka, ručno izrađen u domaćoj radionici 3M Craft Studio iz Hrvatske. Na njemu je ugraviran natpis „Shhhh… baby sleeping – please knock softly”, a vješa se na užetu. Objesite ga na vrata dječje sobe kad beba spava. Ukrasni predmet, nije igračka; držite ga izvan dohvata djeteta.",
    description_en: "A wooden door sign in the shape of a cloud, homemade by 3M Craft Studio from Croatia. It is engraved with \"Shhhh… baby sleeping – please knock softly\" and hangs on a cord. Put it on the nursery door when your baby is asleep. A decorative item, not a toy: keep it out of the child's reach."
  }.freeze

  def up
    PRICES.each do |slug, price|
      bundle = MBundle.where(slug: slug).where.not(price: price).first
      next unless bundle

      bundle.update!(price: price, original_price: nil, discount_percent: 0)
      MPriceChange.create!(bundle_id: bundle.id, price: price, created_at: Time.current)
    end

    MShippingMethod.where(slug: %w[dpd-standard boxnow dpd-cod]).update_all(estimated_days: "1-3", updated_at: Time.current)
    MProduct.where(sku: DOOR_SIGN_SKU).update_all(DOOR_SIGN.merge(updated_at: Time.current))
  end

  def down
    raise ActiveRecord::IrreversibleMigration
  end
end
