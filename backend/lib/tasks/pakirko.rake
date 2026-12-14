namespace :pakirko do
  desc "Check the Pakirko connection: config, token scopes, enabled meta keys. Sends no orders."
  task status: :environment do
    puts "Configured: #{Pakirko::Config.enabled?} (env: #{Pakirko::Config.enabled? ? 'ok' : "missing #{Pakirko::Config.missing.join(', ')}"})"
    next unless Pakirko::Config.enabled?

    puts "Base URL: #{Pakirko::Config.base_url}"
    client = Pakirko::Client.new
    %w[order product].each do |type|
      keys = client.meta_keys(type).to_a
      puts "Enabled meta keys (#{type}): #{keys.empty? ? '(none — Pakirko has not enabled any)' : keys.join(', ')}"
    end
  rescue Pakirko::Client::Error => e
    abort "Pakirko error: #{e.message}"
  end
end
