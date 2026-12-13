module Fiscal
  # Settings for fiscalization (fiskalizacija računa u krajnjoj potrošnji), all from ENV:
  #
  #   FISCAL_ENABLED           "true" to issue receipts at all
  #   FISCAL_ENVIRONMENT       "test" (default, needs a FINA DEMO certificate) or "production"
  #   FISCAL_CERT_P12_BASE64   the FINA application certificate (.p12), base64 encoded ...
  #   FISCAL_CERT_PATH         ... or a path to it (local use)
  #   FISCAL_CERT_PASSWORD     its password
  #
  # The business's own details default to DEFAULTS below; set these only to override them:
  #   FISCAL_OIB               the seller's OIB (must match the certificate)
  #   FISCAL_OPERATOR_OIB      OIB of the person issuing receipts (defaults to FISCAL_OIB)
  #   FISCAL_PREMISES          business premises code registered in ePorezna
  #   FISCAL_DEVICE            device code
  #   FISCAL_SELLER_NAME       printed on the receipt
  #   FISCAL_SELLER_ADDRESS    printed on the receipt
  #   FISCAL_IN_VAT            "true" only if the seller is in the VAT system (paušalni obrt: leave unset)
  #   FISCAL_CA_FILE           PEM bundle of the FINA CAs that issue CIS's TLS certificate
  #                            (default: config/fiscal/fina-ca.pem; they are not in system trust stores)
  #   FISCAL_TIMEOUT           seconds to wait for CIS (default 5)
  module Config
    ENDPOINTS = {
      "test" => "https://cistest.apis-it.hr:8449/FiskalizacijaServiceTest",
      "production" => "https://cis.porezna-uprava.hr:8449/FiskalizacijaService"
    }.freeze

    REQUIRED = %w[FISCAL_CERT_PASSWORD].freeze

    # M-SHIR, the obrt behind LunaBaby. WEB1 is the business premises for internet
    # sales, registered in ePorezna; 1 is the only device.
    DEFAULTS = {
      "FISCAL_OIB" => "46195104508",
      "FISCAL_PREMISES" => "WEB1",
      "FISCAL_DEVICE" => "1",
      "FISCAL_SELLER_NAME" => "M-SHIR, vl. Marin Bilić",
      "FISCAL_SELLER_ADDRESS" => "Dankovečka ulica 116A, 10040 Zagreb"
    }.freeze

    module_function

    def enabled?
      ENV["FISCAL_ENABLED"] == "true"
    end

    # What is missing before receipts can be issued (empty when ready).
    def missing
      missing = REQUIRED.reject { |key| ENV[key].present? }
      missing << "FISCAL_CERT_P12_BASE64 or FISCAL_CERT_PATH" if ENV["FISCAL_CERT_P12_BASE64"].blank? && ENV["FISCAL_CERT_PATH"].blank?
      missing
    end

    def environment
      ENV.fetch("FISCAL_ENVIRONMENT", "test") == "production" ? "production" : "test"
    end

    def endpoint
      ENDPOINTS.fetch(environment)
    end

    def oib = setting("FISCAL_OIB")
    def operator_oib = ENV["FISCAL_OPERATOR_OIB"].presence || oib
    def premises = setting("FISCAL_PREMISES")
    def device = setting("FISCAL_DEVICE")
    def in_vat? = ENV["FISCAL_IN_VAT"] == "true"
    def seller_name = setting("FISCAL_SELLER_NAME")
    def seller_address = setting("FISCAL_SELLER_ADDRESS")

    # ENV when set, else DEFAULTS. ENV values can arrive as binary strings (e.g.
    # without a UTF-8 locale) and these hold "č", "ć"..., hence the encoding.
    def setting(key)
      value = ENV[key].presence || DEFAULTS.fetch(key)
      value.dup.force_encoding(Encoding::UTF_8)
    end

    BUNDLED_CA_FILE = Rails.root.join("config/fiscal/fina-ca.pem").to_s

    def ca_file
      ENV["FISCAL_CA_FILE"].presence || (File.exist?(BUNDLED_CA_FILE) ? BUNDLED_CA_FILE : nil)
    end

    def timeout = ENV.fetch("FISCAL_TIMEOUT", "5").to_f

    def certificate_p12
      if ENV["FISCAL_CERT_P12_BASE64"].present?
        Base64.decode64(ENV["FISCAL_CERT_P12_BASE64"])
      else
        File.binread(ENV.fetch("FISCAL_CERT_PATH"))
      end
    end

    def certificate_password = ENV.fetch("FISCAL_CERT_PASSWORD")
  end
end
