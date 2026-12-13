class SwitchToDpdAndBoxnowShipping < ActiveRecord::Migration[8.1]
  # The warehouse (Pakirko) ships with DPD and BOX NOW, so checkout offers exactly:
  #   dpd-standard  DPD to the home address, paid online
  #   boxnow        BOX NOW parcel locker, paid online
  #   dpd-cod       DPD to the home address, paid in cash to the courier (pouzeće)
  # The old methods are deactivated, not deleted: past orders still point at them.

  class MShippingMethod < ActiveRecord::Base
    self.table_name = "shipping_methods"
  end

  METHODS = [
    {
      slug: "dpd-standard", position: 0, carrier: "DPD", price: 350, free_threshold: 5000, estimated_days: "1-2",
      requires_pickup_point: false, cash_on_delivery: false,
      name_hr: "Standardna dostava DPD", name_en: "DPD Standard Delivery",
      description_hr: "DPD kurir dostavlja paket na vašu adresu.",
      description_en: "A DPD courier delivers the parcel to your address."
    },
    {
      slug: "boxnow", position: 1, carrier: "BOX NOW", price: 250, free_threshold: 5000, estimated_days: "1-2",
      requires_pickup_point: true, cash_on_delivery: false,
      name_hr: "BOX NOW paketomat", name_en: "BOX NOW Parcel Locker",
      description_hr: "Paket preuzimate u BOX NOW paketomatu koji odaberete, kad vam odgovara.",
      description_en: "Collect the parcel from the BOX NOW locker you choose, whenever suits you."
    },
    {
      slug: "dpd-cod", position: 2, carrier: "DPD", price: 350, free_threshold: 5000, estimated_days: "1-2",
      requires_pickup_point: false, cash_on_delivery: true,
      name_hr: "Plaćanje pouzećem DPD", name_en: "DPD Cash on Delivery",
      description_hr: "DPD kurir dostavlja paket na vašu adresu, a narudžbu plaćate kuriru pri preuzimanju.",
      description_en: "A DPD courier delivers the parcel to your address, and you pay the courier when it arrives."
    }
  ].freeze

  def up
    add_column :shipping_methods, :cash_on_delivery, :boolean, default: false, null: false
    add_column :orders, :payment_method, :string, default: "card", null: false
    MShippingMethod.reset_column_information

    MShippingMethod.where.not(slug: METHODS.map { |m| m[:slug] }).update_all(active: false)
    METHODS.each do |attrs|
      method = MShippingMethod.find_or_initialize_by(slug: attrs[:slug])
      method.assign_attributes(attrs.merge(active: true))
      method.save!
    end
  end

  def down
    MShippingMethod.where(slug: METHODS.map { |m| m[:slug] }).where.not(
      id: select_values("SELECT DISTINCT shipping_method_id FROM orders")
    ).delete_all
    MShippingMethod.where(slug: METHODS.map { |m| m[:slug] }).update_all(active: false)
    MShippingMethod.where(slug: %w[standard express pickup]).update_all(active: true)
    remove_column :orders, :payment_method
    remove_column :shipping_methods, :cash_on_delivery
  end
end
