require "nokogiri"

module Fiscal
  # Enveloped XML signature (XMLDSig) as CIS expects it: exclusive C14N,
  # RSA-SHA256, SHA256 digest, Reference to the root element's Id, and the
  # certificate plus issuer/serial in KeyInfo (technical specification v2.7, ch. 7).
  class Signer
    DS = "http://www.w3.org/2000/09/xmldsig#".freeze
    EXC_C14N = "http://www.w3.org/2001/10/xml-exc-c14n#".freeze
    ENVELOPED = "http://www.w3.org/2000/09/xmldsig#enveloped-signature".freeze
    RSA_SHA256 = "http://www.w3.org/2001/04/xmldsig-more#rsa-sha256".freeze
    SHA256 = "http://www.w3.org/2001/04/xmlenc#sha256".freeze

    def initialize(certificate)
      @certificate = certificate
    end

    def sign!(doc, id)
      root = doc.root
      raise ArgumentError, "root element has no Id=#{id}" unless root["Id"] == id

      # Digest of the root without the signature (enveloped-signature transform), exclusive C14N.
      digest = Base64.strict_encode64(OpenSSL::Digest::SHA256.digest(canonical(root)))

      signature = root.add_child(build_signature(id, digest))

      signed_info = signature.at_xpath("ds:SignedInfo", "ds" => DS)
      value = Base64.strict_encode64(@certificate.sign_sha256(canonical(signed_info)))
      signature.at_xpath("ds:SignatureValue", "ds" => DS).content = value
      doc
    end

    # Checks a signed request the way CIS would: digest of the root without the
    # signature, and the signature over SignedInfo with the embedded certificate.
    def self.valid?(xml)
      doc = Nokogiri::XML(xml)
      signature = doc.root.at_xpath("ds:Signature", "ds" => DS) or return false
      cert = OpenSSL::X509::Certificate.new(Base64.decode64(signature.at_xpath(".//ds:X509Certificate", "ds" => DS).text))
      signed_info = signature.at_xpath("ds:SignedInfo", "ds" => DS)
      signed_info_c14n = signed_info.canonicalize(Nokogiri::XML::XML_C14N_EXCLUSIVE_1_0)
      value = Base64.decode64(signature.at_xpath("ds:SignatureValue", "ds" => DS).text)
      expected_digest = signed_info.at_xpath(".//ds:DigestValue", "ds" => DS).text

      signature.unlink
      digest = Base64.strict_encode64(OpenSSL::Digest::SHA256.digest(doc.root.canonicalize(Nokogiri::XML::XML_C14N_EXCLUSIVE_1_0)))
      digest == expected_digest && cert.public_key.verify(OpenSSL::Digest.new("SHA256"), value, signed_info_c14n)
    end

    private

    def canonical(node)
      node.canonicalize(Nokogiri::XML::XML_C14N_EXCLUSIVE_1_0)
    end

    def build_signature(id, digest)
      fragment = <<~XML
        <Signature xmlns="#{DS}">
          <SignedInfo>
            <CanonicalizationMethod Algorithm="#{EXC_C14N}"/>
            <SignatureMethod Algorithm="#{RSA_SHA256}"/>
            <Reference URI="##{id}">
              <Transforms>
                <Transform Algorithm="#{ENVELOPED}"/>
                <Transform Algorithm="#{EXC_C14N}"/>
              </Transforms>
              <DigestMethod Algorithm="#{SHA256}"/>
              <DigestValue>#{digest}</DigestValue>
            </Reference>
          </SignedInfo>
          <SignatureValue/>
          <KeyInfo>
            <X509Data>
              <X509Certificate>#{@certificate.der_base64}</X509Certificate>
              <X509IssuerSerial>
                <X509IssuerName>#{escape(@certificate.issuer_name)}</X509IssuerName>
                <X509SerialNumber>#{@certificate.serial}</X509SerialNumber>
              </X509IssuerSerial>
            </X509Data>
          </KeyInfo>
        </Signature>
      XML
      Nokogiri::XML(fragment.gsub(/>\s+</, "><")).root
    end

    def escape(text)
      text.encode(xml: :text)
    end
  end
end
