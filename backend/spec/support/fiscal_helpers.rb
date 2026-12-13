# A throwaway certificate standing in for the FINA one, and fiscal ENV settings.
module FiscalHelpers
  TEST_OIB = "12345678903".freeze

  def self.p12
    @p12 ||= begin
      key = OpenSSL::PKey::RSA.new(2048)
      cert = OpenSSL::X509::Certificate.new
      cert.version = 2
      cert.serial = 4242
      cert.subject = OpenSSL::X509::Name.parse("/C=HR/O=TEST OBRT HR#{TEST_OIB}/CN=FISKAL 1")
      cert.issuer = OpenSSL::X509::Name.parse("/C=HR/O=Test CA/CN=Test Fiskal CA")
      cert.public_key = key.public_key
      cert.not_before = Time.now - 60
      cert.not_after = Time.now + 365 * 86_400
      cert.sign(key, OpenSSL::Digest.new("SHA256"))
      OpenSSL::PKCS12.create("secret", "fiskal", key, cert).to_der
    end
  end

  FISCAL_ENV = {
    "FISCAL_ENABLED" => "true",
    "FISCAL_ENVIRONMENT" => "test",
    "FISCAL_CERT_PASSWORD" => "secret",
    "FISCAL_OIB" => TEST_OIB,
    "FISCAL_PREMISES" => "WEB1",
    "FISCAL_DEVICE" => "1",
    "FISCAL_SELLER_NAME" => "Test obrt, vl. Ana Anić",
    "FISCAL_SELLER_ADDRESS" => "Ilica 1, 10000 Zagreb"
  }.freeze

  def with_fiscal_env(overrides = {})
    env = FISCAL_ENV.merge("FISCAL_CERT_P12_BASE64" => Base64.strict_encode64(FiscalHelpers.p12)).merge(overrides)
    previous = env.keys.index_with { |k| ENV[k] }
    env.each { |k, v| ENV[k] = v }
    Fiscal::Certificate.reset!
    yield
  ensure
    previous&.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
    Fiscal::Certificate.reset!
  end

  def cis_success(jir = "a1b2c3d4-0000-4000-8000-123456789abc")
    <<~XML
      <soap:Envelope xmlns:soap="http://schemas.xmlsoap.org/soap/envelope/"><soap:Body>
        <tns:RacunOdgovor xmlns:tns="http://www.apis-it.hr/fin/2012/types/f73" Id="G1">
          <tns:Zaglavlje><tns:IdPoruke>x</tns:IdPoruke><tns:DatumVrijeme>13.12.2026T22:00:00</tns:DatumVrijeme></tns:Zaglavlje>
          <tns:Jir>#{jir}</tns:Jir>
        </tns:RacunOdgovor>
      </soap:Body></soap:Envelope>
    XML
  end

  def cis_error(code = "s004", message = "Neispravan digitalni potpis.")
    <<~XML
      <soap:Envelope xmlns:soap="http://schemas.xmlsoap.org/soap/envelope/"><soap:Body>
        <tns:RacunOdgovor xmlns:tns="http://www.apis-it.hr/fin/2012/types/f73">
          <tns:Greske><tns:Greska><tns:SifraGreske>#{code}</tns:SifraGreske><tns:PorukaGreske>#{message}</tns:PorukaGreske></tns:Greska></tns:Greske>
        </tns:RacunOdgovor>
      </soap:Body></soap:Envelope>
    XML
  end
end

RSpec.configure do |config|
  config.include FiscalHelpers
  config.around(:each, :fiscal) { |example| with_fiscal_env { example.run } }
end
