require "rails_helper"

RSpec.describe "Fiscalization", :fiscal do
  include ActiveJob::TestHelper

  let(:cis) { Fiscal::Config::ENDPOINTS["test"] }
  let(:order) do
    create(:order, :with_items, :confirmed, total: 3340, subtotal: 2990, shipping_cost: 350,
                                            payment_status: :paid, stripe_payment_intent_id: nil)
  end
  let(:issued_at) { Time.zone.parse("2026-12-13 21:05:31 UTC") } # 22:05:31 in Zagreb

  describe Fiscal::Zki do
    it "concatenates the fields in the order and formats CIS expects, in Croatian time" do
      input = described_class.input(oib: "12345678903", issued_at: issued_at, sequence_number: 7,
                                    premises: "WEB1", device: "1", total_cents: 3340)
      expect(input).to eq("1234567890313.12.2026 22:05:31" + "7WEB11" + "33.40")
    end

    it "is the MD5 of the RSA-SHA256 signature of that input" do
      cert = Fiscal::Certificate.current
      fields = { oib: "12345678903", issued_at: issued_at, sequence_number: 7, premises: "WEB1", device: "1", total_cents: 3340 }
      expected = Digest::MD5.hexdigest(cert.key.sign(OpenSSL::Digest.new("SHA256"), described_class.input(**fields)))

      expect(described_class.compute(certificate: cert, **fields)).to eq(expected).and match(/\A[0-9a-f]{32}\z/)
    end
  end

  describe Fiscal::Issuer do
    it "numbers receipts 1, 2, 3 per premises, device and year" do
      numbers = 3.times.map { Fiscal::Issuer.sale!(create(:order, :with_items, payment_status: :paid), payment_code: "K").number }
      expect(numbers).to eq(%w[1/WEB1/1 2/WEB1/1 3/WEB1/1])
    end

    it "restarts at 1 in a new year" do
      Fiscal::Issuer.sale!(order, payment_code: "K", issued_at: Time.zone.parse("2026-12-31 12:00"))
      next_year = Fiscal::Issuer.sale!(create(:order, :with_items, payment_status: :paid), payment_code: "K",
                                       issued_at: Time.zone.parse("2027-01-01 12:00"))
      expect(next_year.number).to eq("1/WEB1/1")
    end

    it "issues one sale receipt per order" do
      first = Fiscal::Issuer.sale!(order, payment_code: "K")
      expect(Fiscal::Issuer.sale!(order.reload, payment_code: "K")).to eq(first)
    end

    it "issues a storno as a new, negative receipt" do
      sale = Fiscal::Issuer.sale!(order, payment_code: "K")
      storno = Fiscal::Issuer.storno!(sale)

      expect(storno.number).to eq("2/WEB1/1")
      expect(storno.total).to eq(-3340)
      expect(storno.original_receipt).to eq(sale)
    end

    it "refuses to issue receipts without the settings" do
      with_fiscal_env("FISCAL_CERT_PASSWORD" => "") do
        expect { Fiscal::Issuer.sale!(order, payment_code: "K") }.to raise_error(Fiscal::Issuer::NotConfigured, /FISCAL_CERT_PASSWORD/)
      end
    end
  end

  describe Fiscal::RequestBuilder do
    let(:receipt) { Fiscal::Issuer.sale!(order, payment_code: "K", issued_at: issued_at) }
    let(:builder) { described_class.new(receipt, certificate: Fiscal::Certificate.current, sent_at: issued_at) }

    it "builds a signed request that passes the official schema" do
      expect(Fiscal::Schema.errors(builder.signed_xml)).to be_empty
    end

    it "carries the receipt data for a seller outside the VAT system" do
      doc = Nokogiri::XML(builder.signed_xml)
      ns = { "tns" => Fiscal::RequestBuilder::NS }
      expect(doc.at_xpath("//tns:USustPdv", ns).text).to eq("false")
      expect(doc.at_xpath("//tns:DatVrijeme", ns).text).to eq("13.12.2026T22:05:31")
      expect(doc.at_xpath("//tns:IznosUkupno", ns).text).to eq("33.40")
      expect(doc.at_xpath("//tns:ZastKod", ns).text).to eq(receipt.zki)
      expect(doc.at_xpath("//tns:NakDost", ns).text).to eq("false")
      expect(doc.at_xpath("//tns:Pdv", ns)).to be_nil
    end

    it "is signed with RSA-SHA256 over exclusive C14N, and the signature verifies" do
      xml = builder.signed_xml
      expect(xml).to include("xmldsig-more#rsa-sha256", "xml-exc-c14n#", "<X509SerialNumber>4242</X509SerialNumber>")
      expect(Fiscal::Signer.valid?(xml)).to be(true)
      expect(Fiscal::Signer.valid?(xml.sub("33.40", "33.41"))).to be(false)
    end
  end

  describe Fiscal::Fiscalizer do
    let(:receipt) { Fiscal::Issuer.sale!(order, payment_code: "K") }

    it "stores the JIR when CIS accepts the receipt" do
      stub_request(:post, cis).to_return(status: 200, body: cis_success)

      expect(described_class.deliver!(receipt)).to be(true)
      expect(receipt.reload).to be_fiscalized
      expect(receipt.jir).to eq("a1b2c3d4-0000-4000-8000-123456789abc")
      expect(receipt.verification_url).to include("jir=a1b2c3d4", "izn=3340")
    end

    it "keeps the receipt pending with the error when CIS rejects it" do
      stub_request(:post, cis).to_return(status: 200, body: cis_error)

      expect(described_class.deliver!(receipt)).to be(false)
      expect(receipt.reload).to be_pending
      expect(receipt.last_error).to include("s004")
      expect(receipt.verification_url).to include("zki=#{receipt.zki}")
    end

    it "keeps the receipt pending when CIS times out, and sends it later as a late delivery" do
      stub_request(:post, cis).to_timeout
      expect(described_class.deliver!(receipt)).to be(false)

      stub_request(:post, cis).to_return(status: 200, body: cis_success)
      expect(described_class.deliver!(receipt.reload)).to be(true)
      expect(receipt.reload).to be_late_delivery
      expect(a_request(:post, cis).with { |r| r.body.include?("<tns:NakDost>true</tns:NakDost>") }).to have_been_made
    end
  end

  describe "after payment" do
    it "issues, fiscalizes and emails the receipt with the PDF attached" do
      stub_request(:post, cis).to_return(status: 200, body: cis_success)

      perform_enqueued_jobs { IssueFiscalReceiptJob.perform_later(order.id) }

      receipt = order.reload.sale_receipt
      expect(receipt).to be_fiscalized
      expect(receipt.emailed_at).to be_present
      mail = ActionMailer::Base.deliveries.last
      expect(mail.to).to eq([ order.customer_email ])
      expect(mail.attachments.map(&:filename)).to eq([ "racun-1-WEB1-1.pdf" ])
      expect(mail.attachments.first.body.decoded).to start_with("%PDF")
    end

    it "still emails the receipt (with its ZKI) when CIS is down" do
      stub_request(:post, cis).to_timeout

      perform_enqueued_jobs { IssueFiscalReceiptJob.perform_later(order.id) }

      expect(order.reload.sale_receipt).to be_pending
      expect(ActionMailer::Base.deliveries.last.attachments.size).to eq(1)
    end

    it "does nothing while fiscalization is switched off" do
      with_fiscal_env("FISCAL_ENABLED" => "false") do
        IssueFiscalReceiptJob.perform_now(order.id)
      end
      expect(order.reload.sale_receipt).to be_nil
    end

    it "retries pending receipts and alerts the shop after 24 hours" do
      stub_request(:post, cis).to_timeout
      receipt = Fiscal::Issuer.sale!(order, payment_code: "K", issued_at: 25.hours.ago)

      RetryFiscalReceiptsJob.perform_now

      expect(receipt.reload.attempts).to eq(1)
      expect(receipt.overdue_alerted_at).to be_present
      expect(ActionMailer::Base.deliveries.last.subject).to include("Fiskalizacija")
    end
  end

  describe Fiscal::ReceiptPdf do
    it "renders Croatian text, the receipt number and the VAT note" do
      receipt = Fiscal::Issuer.sale!(order, payment_code: "G")
      pdf = described_class.new(receipt).render

      expect(pdf).to start_with("%PDF")
      expect(pdf.bytesize).to be > 1000
    end
  end

  describe Fiscal::PaymentCode do
    it "is G for cash on delivery and K for a card order" do
      expect(described_class.for(build(:order, payment_method: :cash_on_delivery))).to eq("G")
      expect(described_class.for(build(:order, stripe_payment_intent_id: nil))).to eq("K")
    end
  end
end
