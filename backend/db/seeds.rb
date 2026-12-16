# Development seed data. NOT idempotent: it deletes all orders, shipments,
# products and bundles before recreating the catalogue.
# All monetary values are in cents (e.g. 8990 = €89.90)

# Tests build their own data; seeding the test database breaks them.
return if Rails.env.test?

# Never wipe a live shop by accident (Render's build command used to run this on
# every deploy). Set SEED_PRODUCTION=1 to seed a fresh production database on purpose.
if Rails.env.production? && ENV["SEED_PRODUCTION"] != "1"
  puts "Skipping db:seed in production: it would delete all orders and products. Set SEED_PRODUCTION=1 to force."
  return
end

require "open-uri"
require "nokogiri"
require "fileutils"

FRONTEND_PUBLIC = File.expand_path("../../public/images/products", __dir__)
FileUtils.mkdir_p(FRONTEND_PUBLIC)

# Helper: download product image from faire.com product page
def download_product_image(supplier_url, slug)
  return nil if supplier_url.blank? || !supplier_url.include?("faire.com")

  image_filename = "#{slug}.jpg"
  image_disk_path = File.join(FRONTEND_PUBLIC, image_filename)

  # Skip if already downloaded
  if File.exist?(image_disk_path)
    puts "  Image already exists: #{image_filename}"
    return "/images/products/#{image_filename}"
  end

  puts "  Downloading image for #{slug}..."
  html = URI.parse(supplier_url).open(
    "User-Agent" => "Mozilla/5.0",
    read_timeout: 15,
    open_timeout: 10
  ).read

  doc = Nokogiri::HTML(html)
  og_image = doc.at('meta[property="og:image"]')&.[]("content")

  if og_image.present?
    image_data = URI.parse(og_image).open("User-Agent" => "Mozilla/5.0", read_timeout: 15).read
    File.binwrite(image_disk_path, image_data)
    puts "  Downloaded: #{image_filename} (#{image_data.bytesize} bytes)"
    "/images/products/#{image_filename}"
  else
    puts "  No og:image found for #{slug}"
    nil
  end
rescue StandardError => e
  puts "  Failed to download image for #{slug}: #{e.message}"
  nil
end

puts "Seeding admin user..."
admin = User.find_or_create_by!(email: ENV.fetch("ADMIN_EMAIL", "admin@lunababy.eu")) do |u|
  u.name = "LunaBaby Admin"
  u.role = :admin
  u.language = :hr
  u.password = ENV.fetch("ADMIN_PASSWORD", "admin123!")
end
if admin.password_digest.blank?
  admin.update!(password: ENV.fetch("ADMIN_PASSWORD", "admin123!"))
end

puts "Seeding shipping methods..."
# Same three methods as migration 20261213220000 (DPD, BOX NOW, DPD pouzeće).
[
  {
    slug: "dpd-standard", position: 0, carrier: "DPD", price: 350, free_threshold: 5000, estimated_days: "1-3",
    requires_pickup_point: false, cash_on_delivery: false,
    name_hr: "Standardna dostava DPD", name_en: "DPD Standard Delivery",
    description_hr: "DPD kurir dostavlja paket na vašu adresu.",
    description_en: "A DPD courier delivers the parcel to your address."
  },
  {
    slug: "boxnow", position: 1, carrier: "BOX NOW", price: 250, free_threshold: 5000, estimated_days: "1-3",
    requires_pickup_point: true, cash_on_delivery: false,
    name_hr: "BOX NOW paketomat", name_en: "BOX NOW Parcel Locker",
    description_hr: "Paket preuzimate u BOX NOW paketomatu koji odaberete, kad vam odgovara.",
    description_en: "Collect the parcel from the BOX NOW locker you choose, whenever suits you."
  },
  {
    slug: "dpd-cod", position: 2, carrier: "DPD", price: 350, free_threshold: 5000, estimated_days: "1-3",
    requires_pickup_point: false, cash_on_delivery: true,
    name_hr: "Plaćanje pouzećem DPD", name_en: "DPD Cash on Delivery",
    description_hr: "DPD kurir dostavlja paket na vašu adresu, a narudžbu plaćate kuriru pri preuzimanju.",
    description_en: "A DPD courier delivers the parcel to your address, and you pay the courier when it arrives."
  }
].each do |attrs|
  sm = ShippingMethod.find_or_initialize_by(slug: attrs[:slug])
  sm.assign_attributes(attrs.merge(active: true))
  sm.save!
end
ShippingMethod.where.not(slug: %w[dpd-standard boxnow dpd-cod]).update_all(active: false)

puts "Seeding promo codes..."
[
  { code: "LUNA10", discount_type: :percentage, value: 10, label_hr: "10% popusta", label_en: "10% off" },
  { code: "BEBA20", discount_type: :fixed, value: 2000, min_order_amount: 5000, label_hr: "20€ popusta na narudžbe iznad 50€", label_en: "20€ off orders over 50€" },
  { code: "FREESHIP", discount_type: :free_shipping, value: 0, label_hr: "Besplatna dostava", label_en: "Free shipping" }
].each do |attrs|
  pc = PromoCode.find_or_initialize_by(code: attrs[:code].upcase)
  pc.assign_attributes(attrs)
  pc.save!
end

puts "Seeding products..."
products_data = [
  # === Feeding bundle products ===
  {
    sku: "11", slug: "silicone-bowl",
    name_hr: "Silikonska zdjelica s vakuumskim dnom", name_en: "Silicone Bowl with Suction Base",
    description_hr: "Silikonska zdjelica s vakuumskim dnom koja se čvrsto drži za stol i sprječava prolijevanje hrane.", description_en: "Silicone bowl with suction base that firmly attaches to the table, preventing food spills.",
    sex: :female, purchase_price: 750, purchase_price_with_vat: 938, msrp: 1500,
    supplier_url: "https://www.faire.com/product/p_h6kc2x3s4g",
    stock_quantity: 50, position: 0
  },
  {
    sku: "13", slug: "baby-bottle",
    name_hr: "Bočica", name_en: "Baby Bottle with Handles",
    description_hr: "Bočica za bebe s ergonomskim ručkama za lakše držanje.", description_en: "Baby bottle with ergonomic handles for easier grip.",
    sex: :unisex, purchase_price: 377, purchase_price_with_vat: 471, msrp: 620,
    supplier_url: "https://www.faire.com/product/p_bxz6vbvg7n",
    stock_quantity: 50, position: 1
  },
  {
    sku: "14", slug: "three-compartment-container",
    name_hr: "Trodjelna posuda za hranu", name_en: "Three-Compartment Food Container",
    description_hr: "Praktična trodjelna posuda za čuvanje i serviranje bebine hrane.", description_en: "Practical three-compartment container for storing and serving baby food.",
    sex: :unisex, purchase_price: 316, purchase_price_with_vat: 395, msrp: 490,
    supplier_url: "https://www.faire.com/product/p_k568dsa864",
    stock_quantity: 50, position: 2
  },
  {
    sku: "15", slug: "fork-and-spoon",
    name_hr: "Vilica i žlica", name_en: "Fork and Spoon Set",
    description_hr: "Set vilice i žlice za bebe, ergonomski oblikovane za male ručice.", description_en: "Baby fork and spoon set, ergonomically designed for little hands.",
    sex: :unisex, purchase_price: 597, purchase_price_with_vat: 746, msrp: 1195,
    supplier_url: "https://www.faire.com/product/p_p7qq4wu255",
    stock_quantity: 50, position: 3
  },
  {
    sku: "9", slug: "baby-girl-bib",
    name_hr: "Portiklica za curicu", name_en: "Baby Girl Bib",
    description_hr: "Slatka portiklica za curicu, mekana i upijajuća.", description_en: "Cute baby girl bib, soft and absorbent.",
    sex: :female, purchase_price: 368, purchase_price_with_vat: 460, msrp: 736,
    supplier_url: "https://www.faire.com/product/p_3npnnkhxq5",
    stock_quantity: 50, position: 4
  },
  # === Bath bundle products ===
  {
    sku: "10", slug: "rubber-duck",
    name_hr: "Patkica", name_en: "Rubber Duck",
    description_hr: "Klasična gumena patkica za kupanje, sigurna za bebe.", description_en: "Classic rubber duck for bath time, safe for babies.",
    sex: :unisex, purchase_price: 180, purchase_price_with_vat: 225, msrp: 495,
    supplier_url: "https://www.faire.com/product/p_vsmqpy93hd",
    stock_quantity: 50, position: 5
  },
  {
    sku: "12", slug: "bath-accessories-set",
    name_hr: "Set za kupanje", name_en: "Bath Accessories Set",
    description_hr: "Kompletni set pribora za kupanje bebe.", description_en: "Complete baby bath accessories set.",
    sex: :unisex, purchase_price: 1454, purchase_price_with_vat: 1818, msrp: 2290,
    supplier_url: "https://www.faire.com/product/p_ph9qf7tugr",
    stock_quantity: 50, position: 6
  },
  {
    sku: "6", slug: "baby-comb",
    name_hr: "Češalj", name_en: "Baby Comb",
    description_hr: "Nježni češalj za bebinu osjetljivu kosu i tjeme.", description_en: "Gentle comb for baby's sensitive hair and scalp.",
    sex: :unisex, purchase_price: 295, purchase_price_with_vat: 369, msrp: 695,
    supplier_url: "https://www.faire.com/product/p_hq7zajvksq",
    stock_quantity: 50, position: 7
  },
  {
    sku: "7", slug: "hooded-towel",
    name_hr: "Ručnik s kapuljačom", name_en: "Hooded Towel",
    description_hr: "Mekani ručnik s kapuljačom koji bebu grije nakon kupanja.", description_en: "Soft hooded towel for keeping baby warm after bath.",
    sex: :unisex, purchase_price: 690, purchase_price_with_vat: 863, msrp: 1587,
    supplier_url: "https://www.faire.com/product/p_4pgawpwza7",
    stock_quantity: 50, position: 8
  },
  {
    sku: "8", slug: "water-thermometer",
    name_hr: "Termometar", name_en: "Water Thermometer",
    description_hr: "Termometar za mjerenje temperature vode za kupanje bebe.", description_en: "Thermometer for measuring baby bath water temperature.",
    sex: :unisex, purchase_price: 238, purchase_price_with_vat: 298, msrp: 390,
    supplier_url: "https://www.faire.com/product/p_ewsgmnkwhv",
    stock_quantity: 50, position: 9
  },
  # === Sleep bundle products ===
  {
    sku: "1", slug: "baby-girl-comforter",
    name_hr: "Tješilica za curicu", name_en: "Baby Girl Comforter",
    description_hr: "Mekana tješilica za curicu koja pruža osjećaj sigurnosti.", description_en: "Soft comforter for baby girl that provides a sense of security.",
    sex: :female, purchase_price: 549, purchase_price_with_vat: 686, msrp: 549,
    supplier_url: "https://www.faire.com/product/p_47es6r9h9k",
    stock_quantity: 50, position: 10
  },
  {
    sku: "2", slug: "silicone-night-light",
    name_hr: "Silikonsko svjetlo", name_en: "Silicone Night Light",
    description_hr: "Mekano silikonsko noćno svjetlo s promjenjivim bojama.", description_en: "Soft silicone night light with color-changing modes.",
    sex: :unisex, purchase_price: 580, purchase_price_with_vat: 725, msrp: 1360,
    supplier_url: "https://www.faire.com/product/p_f5ksgnybhm",
    stock_quantity: 50, position: 11
  },
  {
    sku: "3", slug: "baby-sleeping-sign",
    name_hr: "Beba spava znak", name_en: "Baby Sleeping Sign",
    description_hr: "Drveni znak za vrata, ručno izrađen u domaćoj radionici 3M Craft Studio iz Hrvatske.", description_en: "A wooden door sign, homemade by 3M Craft Studio from Croatia.",
    sex: :unisex, purchase_price: 100, purchase_price_with_vat: 125, msrp: 500,
    supplier_name: "3M Craft Studio", image_path: "/images/products/baby-sleeping-sign.jpg",
    stock_quantity: 50, position: 12
  },
  {
    sku: "4", slug: "white-noise-machine",
    name_hr: "Uređaj za bijeli zvuk + svjetlo", name_en: "White Noise Machine with Light",
    description_hr: "Uređaj za bijeli zvuk s integriranim noćnim svjetlom za umirujuće spavanje.", description_en: "White noise machine with integrated night light for soothing sleep.",
    sex: :unisex, purchase_price: 999, purchase_price_with_vat: 1249, msrp: 2499,
    supplier_url: "https://www.faire.com/product/p_23cgqmv665",
    stock_quantity: 50, position: 13
  },
  {
    sku: "5", slug: "baby-monitor",
    name_hr: "Baby monitor", name_en: "Baby Monitor",
    description_hr: "Baby monitor za sigurno praćenje bebe tijekom spavanja.", description_en: "Baby monitor for safe monitoring of your baby during sleep.",
    sex: :unisex, purchase_price: 3218, purchase_price_with_vat: 4023, msrp: 4990,
    supplier_url: "https://www.faire.com/product/p_2x6wd7swxq",
    stock_quantity: 50, position: 14
  },
  # === Shared product (Bath + Sleep) ===
  {
    sku: "16", slug: "pacifier-clip",
    name_hr: "Držač za dudu", name_en: "Pacifier Clip",
    description_hr: "Praktičan držač za dudu koji sprječava padanje na pod.", description_en: "Practical pacifier clip that prevents dropping on the floor.",
    sex: :unisex, purchase_price: 386, purchase_price_with_vat: 483, msrp: 690,
    stock_quantity: 50, position: 15
  }
]

# Clear old data and recreate
puts "Clearing old data..."
OrderStatusTransition.delete_all
Shipment.delete_all
OrderItem.delete_all
Order.delete_all
BundleItem.delete_all
BundlePriceChange.delete_all
Bundle.delete_all
Product.delete_all

product_records = {}
products_data.each do |data|
  slug = data.delete(:slug)
  supplier_url = data[:supplier_url]

  # Download image from supplier page
  data[:image_path] ||= download_product_image(supplier_url, slug)

  product = Product.create!(data)
  product_records[slug] = product
  puts "  Created product: #{product.name_hr} (SKU: #{product.sku})"
end

puts "\nSeeding bundles..."
bundles_data = [
  {
    slug: "first-bites", category: "feeding", emoji: "🥣",
    color_from: "gold-light", color_to: "blush-light",
    price: 4390, position: 0, warehouse_sku: "LB-001", stock_quantity: 9,
    image_path: "/images/bundles/feeding-box.jpg",
    name_hr: "Prvi zalogaji", name_en: "First Bites",
    short_description_hr: "Osnove za prve obroke na žličicu",
    short_description_en: "The essentials for first spoon-fed meals",
    description_hr: "Mali set za početak dohrane: silikonska zdjelica s vakuumskim dnom koja ostaje na stolu, vilica i žlica za male ruke te portiklica. Sve što trebate za prve zalogaje, složeno u jednu kutiju.",
    description_en: "A small set for starting solids: a silicone bowl with a suction base that stays put on the table, a fork and spoon for little hands, and a bib. Everything you need for the first bites, packed in one box.",
    items: [
      { product_slug: "silicone-bowl", quantity: 1 },
      { product_slug: "fork-and-spoon", quantity: 1 },
      { product_slug: "baby-girl-bib", quantity: 1 }
    ]
  },
  {
    slug: "first-bites-plus", category: "feeding", emoji: "🍼",
    color_from: "gold-light", color_to: "blush-light",
    price: 10_500, position: 1, warehouse_sku: "LB-002", stock_quantity: 5,
    image_path: "/images/bundles/feeding-box-large.jpg",
    name_hr: "Prvi zalogaji Plus", name_en: "First Bites Plus",
    short_description_hr: "Kompletan set za hranjenje, od bočice do zdjelice",
    short_description_en: "The complete feeding set, from bottle to bowl",
    description_hr: "Sve iz paketa Prvi zalogaji, uz bočicu s ručkama i trodjelnu posudu za hranu. Silikonska zdjelica s vakuumskim dnom, vilica i žlica, portiklica, bočica i posuda – kompletan set za hranjenje na jednom mjestu.",
    description_en: "Everything in First Bites, plus a baby bottle with handles and a three-compartment food container. A silicone suction bowl, fork and spoon, bib, bottle and container – the complete feeding set in one box.",
    items: [
      { product_slug: "silicone-bowl", quantity: 1 },
      { product_slug: "baby-bottle", quantity: 1 },
      { product_slug: "three-compartment-container", quantity: 1 },
      { product_slug: "fork-and-spoon", quantity: 1 },
      { product_slug: "baby-girl-bib", quantity: 1 }
    ]
  },
  {
    slug: "bubbles-and-cuddles", category: "bath", emoji: "🛁",
    color_from: "teal-pale", color_to: "teal-light",
    price: 7000, position: 2, warehouse_sku: "LB-003", stock_quantity: 14,
    image_path: "/images/bundles/bath-box.jpg",
    name_hr: "Prvo kupanje", name_en: "Bubbles & Cuddles",
    short_description_hr: "Sve za sigurno i ugodno kupanje",
    short_description_en: "Everything for safe, cosy bath time",
    description_hr: "Pretvorite kupanje u ugodno i sigurno iskustvo za vašu bebu. Uključuje dvije patkice, set za njegu, češalj, ručnik s kapuljačom, termometar za vodu i držač za dudu.",
    description_en: "Turn bath time into a safe, cosy ritual for your baby. Includes two rubber ducks, a grooming set, a comb, a hooded towel, a water thermometer and a pacifier clip.",
    items: [
      { product_slug: "rubber-duck", quantity: 2 },
      { product_slug: "bath-accessories-set", quantity: 1 },
      { product_slug: "baby-comb", quantity: 1 },
      { product_slug: "hooded-towel", quantity: 1 },
      { product_slug: "water-thermometer", quantity: 1 },
      { product_slug: "pacifier-clip", quantity: 1 }
    ]
  },
  {
    slug: "sweet-dreams", category: "sleep", emoji: "🌙",
    color_from: "teal-light", color_to: "lavender-light",
    price: 3290, position: 3, warehouse_sku: "LB-004", stock_quantity: 7,
    image_path: "/images/bundles/sleep-box.jpg",
    name_hr: "Slatki snovi", name_en: "Sweet Dreams",
    short_description_hr: "Mala rutina za laku noć",
    short_description_en: "A little bedtime routine",
    description_hr: "Sve za mirnu rutinu prije spavanja: mekana tješilica, silikonsko noćno svjetlo i znak „Beba spava” za vrata sobe.",
    description_en: "Everything for a calm bedtime routine: a soft comforter, a silicone night light and a “baby sleeping” sign for the nursery door.",
    items: [
      { product_slug: "baby-girl-comforter", quantity: 1 },
      { product_slug: "silicone-night-light", quantity: 1 },
      { product_slug: "baby-sleeping-sign", quantity: 1 }
    ]
  },
  {
    slug: "sweet-dreams-plus", category: "sleep", emoji: "🌙",
    color_from: "teal-light", color_to: "lavender-light",
    badge: :popular, price: 11_500, position: 4, warehouse_sku: "LB-005", stock_quantity: 5,
    image_path: "/images/bundles/sleep-box-large.jpg",
    name_hr: "Slatki snovi Plus", name_en: "Sweet Dreams Plus",
    short_description_hr: "Mirne noći za bebe i roditelje",
    short_description_en: "Peaceful nights for babies and parents",
    description_hr: "Sve iz paketa Slatki snovi, uz uređaj za bijeli zvuk sa svjetlom, baby monitor i držač za dudu. Tješilica, noćno svjetlo, znak za vrata i sve što vam treba za mirne noći i bezbrižne roditelje.",
    description_en: "Everything in Sweet Dreams, plus a white noise machine with light, a baby monitor and a pacifier clip. A comforter, night light, door sign and everything you need for peaceful nights and relaxed parents.",
    items: [
      { product_slug: "baby-girl-comforter", quantity: 1 },
      { product_slug: "silicone-night-light", quantity: 1 },
      { product_slug: "baby-sleeping-sign", quantity: 1 },
      { product_slug: "white-noise-machine", quantity: 1 },
      { product_slug: "baby-monitor", quantity: 1 },
      { product_slug: "pacifier-clip", quantity: 1 }
    ]
  }
]

bundles_data.each do |data|
  items = data.delete(:items)
  bundle = Bundle.create!(data)

  items.each_with_index do |item_data, idx|
    product = product_records[item_data[:product_slug]]
    bundle.bundle_items.create!(
      product: product,
      quantity: item_data[:quantity],
      position: idx
    )
  end

  puts "  Created bundle: #{bundle.name_hr} (#{bundle.bundle_items.count} items, stock: #{bundle.stock_quantity})"
end

puts "\nSeed complete!"
puts "  #{Product.count} products"
puts "  #{Bundle.count} bundles"
puts "  #{BundleItem.count} bundle-item associations"
puts "  #{ShippingMethod.count} shipping methods"
puts "  #{PromoCode.count} promo codes"
puts "  #{User.where(role: :admin).count} admin user(s)"
