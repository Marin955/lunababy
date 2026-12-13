require "net/http"
require "nokogiri"

module Fiscal
  # Talks to the Tax Administration's fiscalization service (CIS) over SOAP 1.1.
  # One-way TLS (no client certificate); the request itself is signed.
  class Client
    class Error < StandardError; end
    # CIS answered with error codes (e.g. s004 invalid signature, s005 OIB mismatch).
    class Rejected < Error
      attr_reader :codes

      def initialize(codes, message)
        @codes = codes
        super(message)
      end
    end

    SOAP_NS = "http://schemas.xmlsoap.org/soap/envelope/".freeze
    ACTION = "http://e-porezna.porezna-uprava.hr/fiskalizacija/2012/services/FiskalizacijaService".freeze

    def initialize(endpoint: Config.endpoint, timeout: Config.timeout, ca_file: Config.ca_file, certificate: nil)
      @endpoint = URI(endpoint)
      @timeout = timeout
      @ca_file = ca_file
      @certificate = certificate
    end

    # Returns the JIR, or raises Error / Rejected.
    def fiscalize(receipt, late_delivery: false)
      xml = RequestBuilder.new(receipt, certificate: certificate, late_delivery: late_delivery).signed_xml
      response = post(envelope(xml), "#{ACTION}/racuni")
      jir = response.at_xpath("//tns:RacunOdgovor/tns:Jir", "tns" => RequestBuilder::NS)&.text
      return jir if jir.present?

      raise_errors!(response)
      raise Error, "CIS answered without a JIR"
    end

    # Connectivity check: CIS returns the text. No certificate, no record.
    def echo(text = "LunaBaby echo")
      body = %(<tns:EchoRequest xmlns:tns="#{RequestBuilder::NS}">#{text.encode(xml: :text)}</tns:EchoRequest>)
      post(envelope(body), "#{ACTION}/echo").at_xpath("//tns:EchoResponse", "tns" => RequestBuilder::NS)&.text
    end

    private

    def certificate
      @certificate ||= Certificate.current
    end

    # The system's trusted roots plus the FINA CAs (CIS uses "Fina RDC 2020" in
    # production and "Fina Demo CA 2020" in test, which no system trusts by default).
    def cert_store
      store = OpenSSL::X509::Store.new
      store.set_default_paths
      store.add_file(@ca_file) if @ca_file
      store
    end

    def envelope(body)
      %(<?xml version="1.0" encoding="UTF-8"?><soapenv:Envelope xmlns:soapenv="#{SOAP_NS}"><soapenv:Body>#{body}</soapenv:Body></soapenv:Envelope>)
    end

    def post(payload, action)
      http = Net::HTTP.new(@endpoint.host, @endpoint.port)
      http.use_ssl = true
      http.verify_mode = OpenSSL::SSL::VERIFY_PEER
      http.min_version = OpenSSL::SSL::TLS1_2_VERSION
      http.cert_store = cert_store
      http.open_timeout = @timeout
      http.read_timeout = @timeout
      http.write_timeout = @timeout

      request = Net::HTTP::Post.new(@endpoint.request_uri)
      request["Content-Type"] = "text/xml; charset=utf-8"
      request["SOAPAction"] = action
      request.body = payload

      response = http.request(request)
      doc = Nokogiri::XML(response.body.to_s)
      raise_errors!(doc) unless response.is_a?(Net::HTTPSuccess)
      doc
    rescue Net::OpenTimeout, Net::ReadTimeout, Net::WriteTimeout, SocketError, SystemCallError, OpenSSL::SSL::SSLError, IOError => e
      raise Error, "CIS unreachable: #{e.class}: #{e.message}"
    end

    def raise_errors!(doc)
      errors = doc.xpath("//tns:Greske/tns:Greska", "tns" => RequestBuilder::NS).map do |g|
        [ g.at_xpath("tns:SifraGreske", "tns" => RequestBuilder::NS)&.text, g.at_xpath("tns:PorukaGreske", "tns" => RequestBuilder::NS)&.text ]
      end
      if errors.any?
        raise Rejected.new(errors.map(&:first), "CIS rejected the receipt: " + errors.map { |code, msg| "#{code} #{msg}" }.join("; "))
      end

      fault = doc.at_xpath("//soapenv:Fault/faultstring", "soapenv" => SOAP_NS)&.text
      raise Error, "CIS SOAP fault: #{fault}" if fault.present?
    end
  end
end
