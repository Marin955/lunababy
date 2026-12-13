module Fiscal
  # ZKI (zaštitni kod izdavatelja): the issuer's protection code, computed here
  # without contacting the Tax Administration.
  #
  #   OIB + date/time ("dd.MM.yyyy HH:mm:ss") + receipt sequence number + premises code
  #   + device code + total ("1234.56"), signed with RSA-SHA256 using the FINA key,
  #   then the signature MD5-hashed to 32 lowercase hex characters.
  module Zki
    module_function

    def input(oib:, issued_at:, sequence_number:, premises:, device:, total_cents:)
      [ oib, Format.datetime(issued_at), sequence_number.to_s, premises, device, Format.amount(total_cents) ].join
    end

    def compute(certificate:, **fields)
      Digest::MD5.hexdigest(certificate.sign_sha256(input(**fields)))
    end
  end
end
