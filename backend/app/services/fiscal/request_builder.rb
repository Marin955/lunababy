require "nokogiri"

module Fiscal
  # Builds the signed RacunZahtjev for a receipt (technical specification v2.7).
  # Only the elements a seller outside the VAT system needs: no Pdv block.
  class RequestBuilder
    NS = "http://www.apis-it.hr/fin/2012/types/f73".freeze
    DS = "http://www.w3.org/2000/09/xmldsig#".freeze
    ROOT_ID = "RacunZahtjev".freeze

    def initialize(receipt, certificate:, late_delivery: false, message_id: SecureRandom.uuid, sent_at: Time.current)
      @receipt = receipt
      @certificate = certificate
      @late_delivery = late_delivery
      @message_id = message_id
      @sent_at = sent_at
    end

    # The signed <tns:RacunZahtjev> element as an XML string (no SOAP envelope).
    def signed_xml
      doc = unsigned_document
      Signer.new(@certificate).sign!(doc, ROOT_ID)
      doc.root.to_xml(save_with: Nokogiri::XML::Node::SaveOptions::AS_XML | Nokogiri::XML::Node::SaveOptions::NO_DECLARATION)
    end

    def unsigned_document
      r = @receipt
      builder = Nokogiri::XML::Builder.new(encoding: "UTF-8") do |xml|
        xml["tns"].RacunZahtjev("xmlns:tns" => NS, "Id" => ROOT_ID) do
          xml["tns"].Zaglavlje do
            xml["tns"].IdPoruke @message_id.downcase
            xml["tns"].DatumVrijeme Format.xml_datetime(@sent_at)
          end
          xml["tns"].Racun do
            xml["tns"].Oib r.seller_oib
            xml["tns"].USustPdv Config.in_vat?.to_s
            # The original issue time, also on a late delivery: the ZKI was computed from it.
            xml["tns"].DatVrijeme Format.xml_datetime(r.issued_at)
            xml["tns"].OznSlijed "N" # numbered per device (premises + device)
            xml["tns"].BrRac do
              xml["tns"].BrOznRac r.sequence_number.to_s
              xml["tns"].OznPosPr r.premises_code
              xml["tns"].OznNapUr r.device_code
            end
            xml["tns"].IznosUkupno Format.amount(r.total)
            xml["tns"].NacinPlac r.payment_code
            xml["tns"].OibOper r.operator_oib
            xml["tns"].ZastKod r.zki
            xml["tns"].NakDost @late_delivery.to_s
          end
        end
      end
      builder.doc
    end
  end
end
