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
    puts "OIB in certificate: #{cert.oib.inspect} / FISCAL_OIB: #{ENV['FISCAL_OIB'].inspect}"
    abort "OIB mismatch: CIS would reject every receipt (s005)" if ENV["FISCAL_OIB"].present? && cert.oib != ENV["FISCAL_OIB"]

    # A sample receipt that is never saved.
    order = Order.new(order_number: "LB-VERIFY", total: 3340)
    receipt = FiscalReceipt.new(order: order, kind: "sale", year: Time.current.year, sequence_number: 1,
                                premises_code: ENV.fetch("FISCAL_PREMISES", "WEB1"), device_code: ENV.fetch("FISCAL_DEVICE", "1"),
                                issued_at: Time.current, total: 3340, payment_code: "K",
                                seller_oib: ENV.fetch("FISCAL_OIB", cert.oib), operator_oib: ENV.fetch("FISCAL_OPERATOR_OIB", cert.oib),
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
