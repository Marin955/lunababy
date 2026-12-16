class Bundle < ApplicationRecord
  has_many :bundle_items, dependent: :destroy
  has_many :products, through: :bundle_items
  has_many :order_items, dependent: :restrict_with_error
  has_many :price_changes, class_name: "BundlePriceChange", dependent: :destroy

  enum :badge, { new: 0, popular: 1, sale: 2 }, prefix: true

  validates :slug, presence: true, uniqueness: true
  validates :name_hr, presence: true
  validates :name_en, presence: true
  validates :price, presence: true, numericality: { greater_than_or_equal_to: 0 }
  validates :discount_percent, numericality: { in: 0..100 }
  # Packed boxes ready to sell. The products inside have their own counts, which do not limit sales.
  validates :stock_quantity, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  # Pakirko's SKU for the box (sent on every order line); Pakirko allows 100 characters.
  validates :warehouse_sku, uniqueness: true, length: { maximum: 100 }, allow_nil: true

  before_validation :apply_discount
  after_save :record_price_change, if: :saved_change_to_price?

  LOW_STOCK_THRESHOLD = 5

  scope :active, -> { where(active: true) }
  scope :low_stock, -> { where(stock_quantity: ..LOW_STOCK_THRESHOLD) }

  def in_stock?
    active && stock_quantity > 0
  end

  # The product page shows what the box cost on this day ("Cijena na 16.12."), the
  # anchor price (sidrena cijena). It is the day the current prices took effect.
  # The date is also written out in messages/*.json (bundle.referencePrice).
  REFERENCE_PRICE_DATE = Date.new(2026, 12, 16)

  # The price in effect at the end of REFERENCE_PRICE_DATE (Croatian time), or nil
  # for a box that was not on sale yet.
  def reference_price
    end_of_day = REFERENCE_PRICE_DATE.in_time_zone("Europe/Zagreb").end_of_day
    price_changes.where(created_at: ..end_of_day).order(created_at: :desc).pick(:price)
  end

  private

  def record_price_change
    price_changes.create!(price: price)
  end

  def apply_discount
    return unless discount_percent_changed? || original_price_changed?

    if discount_percent > 0
      self.original_price ||= price
      self.price = (original_price * (100 - discount_percent) / 100.0).round
    elsif discount_percent_changed? && discount_percent.zero? && original_price.present?
      self.price = original_price
      self.original_price = nil
    end
  end
end
