module Fiscal
  # The FINA application certificate (.p12) and its private key.
  class Certificate
    class Error < StandardError; end

    attr_reader :key, :certificate

    def self.current
      @current ||= load_from_config
    end

    def self.reset!
      @current = nil
    end

    def self.load_from_config
      new(Config.certificate_p12, Config.certificate_password)
    end

    def initialize(p12_bytes, password)
      pkcs12 = open_pkcs12(p12_bytes, password)
      @key = pkcs12.key
      @certificate = pkcs12.certificate
    end

    # FINA .p12 files use old encryption (RC2/3DES with SHA1), which OpenSSL 3+
    # only reads with its "legacy" provider loaded.
    def open_pkcs12(bytes, password)
      OpenSSL::PKCS12.new(bytes, password)
    rescue OpenSSL::PKCS12::PKCS12Error => e
      raise Error, "could not open the fiscal certificate: #{e.message}" if @legacy_tried || !defined?(OpenSSL::Provider)

      @legacy_tried = true
      begin
        OpenSSL::Provider.load("legacy")
        OpenSSL::Provider.load("default")
      rescue OpenSSL::Provider::ProviderError
        raise Error, "could not open the fiscal certificate (wrong password?): #{e.message}"
      end
      retry
    end
    private :open_pkcs12

    # RSA-SHA256, PKCS#1 v1.5: used for both the ZKI and the XML signature
    # (technical specification v2.7; CIS rejects SHA1 in production from 1 Jan 2027).
    def sign_sha256(data)
      key.sign(OpenSSL::Digest.new("SHA256"), data)
    end

    def der_base64
      Base64.strict_encode64(certificate.to_der)
    end

    # Issuer in RFC 2253 form, as XML signatures expect it ("CN=...,O=...,C=HR").
    def issuer_name
      certificate.issuer.to_s(OpenSSL::X509::Name::RFC2253)
    end

    def serial
      certificate.serial.to_s
    end

    def subject
      certificate.subject.to_s(OpenSSL::X509::Name::RFC2253)
    end

    def not_after
      certificate.not_after
    end

    # The OIB is in the subject, e.g. "O=M-SHIR ... HR46195104508" or serialNumber.
    def oib
      subject[/(?:HR)?(\d{11})/, 1]
    end
  end
end
