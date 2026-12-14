module Fiscal
  # The CIS request schema (fiskalizacija u krajnjoj potrošnji, WSDL/XSD bundle v1.10),
  # for checking requests offline before anything is sent.
  module Schema
    PATH = Rails.root.join("config/fiscal/fiskalizacija-schema.xsd")

    module_function

    def errors(document)
      schema.validate(document.is_a?(String) ? Nokogiri::XML(document) : document).map(&:message)
    end

    def schema
      @schema ||= Nokogiri::XML::Schema.from_document(Nokogiri::XML(File.read(PATH), PATH.to_s))
    end
  end
end
