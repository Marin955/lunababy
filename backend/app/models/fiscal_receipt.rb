# A fiscalized receipt (račun) for an order. The ZKI is computed when the
# receipt is issued; the JIR arrives once the Tax Administration (CIS) accepts it.
# A storno is a separate negative receipt that cancels an earlier one.
class FiscalReceipt < ApplicationRecord
  belongs_to :order
  belongs_to :original_receipt, class_name: "FiscalReceipt", optional: true
  has_one :storno, -> { where(kind: "storno") }, class_name: "FiscalReceipt", foreign_key: :original_receipt_id

  enum :kind, { sale: "sale", storno: "storno" }, suffix: true
  enum :status, { pending: "pending", fiscalized: "fiscalized" }

  # K card, G cash (incl. cash on delivery), T bank transfer, O other (PayPal, Revolut Pay...)
  PAYMENT_CODES = %w[K G T O].freeze
  PAYMENT_LABELS = {
    "hr" => { "K" => "Kartica", "G" => "Gotovina", "T" => "Transakcijski račun", "O" => "Ostalo" },
    "en" => { "K" => "Card", "G" => "Cash", "T" => "Bank transfer", "O" => "Other" }
  }.freeze

  validates :year, :sequence_number, :premises_code, :device_code, :issued_at, :total, :zki, presence: true
  validates :payment_code, inclusion: { in: PAYMENT_CODES }
  validates :environment, inclusion: { in: %w[test production] }

  scope :awaiting_cis, -> { pending.order(:issued_at) }

  # Next number for this premises/device and calendar year. Call inside a
  # transaction: the advisory lock is held until it commits, so two receipts
  # can never get the same number (works through the Supabase transaction pooler).
  def self.next_sequence_number(premises:, device:, year:)
    connection.execute("SELECT pg_advisory_xact_lock(#{connection.quote(lock_key(premises, device, year))})")
    where(premises_code: premises, device_code: device, year: year).maximum(:sequence_number).to_i + 1
  end

  def self.lock_key(premises, device, year)
    Zlib.crc32("fiscal_receipts/#{premises}/#{device}/#{year}")
  end

  def number
    "#{sequence_number}/#{premises_code}/#{device_code}"
  end

  # Link printed as a QR code, where the customer checks the receipt with the Tax Administration.
  def verification_url
    # Same parameter order as the specification: jir (or zki before CIS answers), datv, izn in cents.
    code = jir.present? ? "jir=#{jir}" : "zki=#{zki}"
    "https://porezna.gov.hr/rn?#{code}&datv=#{Fiscal::Format.local(issued_at).strftime('%Y%m%d_%H%M')}&izn=#{total}"
  end

  def payment_label(locale)
    PAYMENT_LABELS.fetch(locale.to_s == "en" ? "en" : "hr").fetch(payment_code)
  end
end
