namespace :fiscal do
  desc "Offline check of the fiscal setup: certificate, ZKI, signed request, XSD. Sends nothing."
  task verify: :environment do
    puts "Environment: #{Fiscal::Config.environment} (#{Fiscal::Config.endpoint})"
    missing = Fiscal::Config.missing
    puts "Missing settings: #{missing.join(', ')}" if missing.any?

    cert = Fiscal::Certificate.load_from_config
    puts "Certificate: #{cert.subject}"
    puts "Issuer:      #{cert.issuer_name}"
    puts "Valid until: #{cert.not_after}"
    # The same settings real receipts use (ENV, else Fiscal::Config::DEFAULTS).
    puts "OIB in certificate: #{cert.oib.inspect} / seller OIB: #{Fiscal::Config.oib.inspect}"
    abort "OIB mismatch: CIS would reject every receipt (s005)" if cert.oib != Fiscal::Config.oib
    puts "Premises/device: #{Fiscal::Config.premises}/#{Fiscal::Config.device}"

    # A sample receipt that is never saved.
    order = Order.new(order_number: "LB-VERIFY", total: 3340)
    receipt = FiscalReceipt.new(order: order, kind: "sale", year: Time.current.year, sequence_number: 1,
                                premises_code: Fiscal::Config.premises, device_code: Fiscal::Config.device,
                                issued_at: Time.current, total: 3340, payment_code: "K",
                                seller_oib: Fiscal::Config.oib, operator_oib: Fiscal::Config.operator_oib,
                                environment: Fiscal::Config.environment)
    receipt.zki = Fiscal::Zki.compute(certificate: cert, oib: receipt.seller_oib, issued_at: receipt.issued_at,
                                      sequence_number: 1, premises: receipt.premises_code, device: receipt.device_code, total_cents: 3340)
    puts "ZKI input:   #{Fiscal::Zki.input(oib: receipt.seller_oib, issued_at: receipt.issued_at, sequence_number: 1, premises: receipt.premises_code, device: receipt.device_code, total_cents: 3340)}"
    puts "ZKI:         #{receipt.zki}"

    xml = Fiscal::RequestBuilder.new(receipt, certificate: cert).signed_xml
    puts "Signature:   #{Fiscal::Signer.valid?(xml) ? 'valid' : 'INVALID'}"

    errors = Fiscal::Schema.errors(xml)
    puts "XSD:         #{errors.empty? ? 'valid' : errors.join('; ')}"
    puts "QR link:     #{receipt.verification_url}"

    path = Rails.root.join("tmp/fiscal-verify-request.xml")
    File.write(path, xml)
    puts "Signed request written to #{path}"
  end

  desc "Connectivity check against CIS (echo: no certificate, no receipt, nothing recorded)"
  task echo: :environment do
    puts "Echo from #{Fiscal::Config.endpoint}: #{Fiscal::Client.new.echo.inspect}"
  end
end
