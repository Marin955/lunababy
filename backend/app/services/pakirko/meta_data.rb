module Pakirko
  # Which structured meta_data keys Pakirko has enabled for our client, per
  # record type ("order", "product"). Pakirko sets these up on their side and
  # we can only send keys that are allowed, so we fetch and cache the list and
  # send the subset that is currently enabled. Empty until Pakirko turns keys
  # on, so today nothing structured is sent and the free-text fields carry it.
  module MetaData
    TTL = 10.minutes
    @cache = {}
    @mutex = Mutex.new

    module_function

    def allowed(type, client:)
      @mutex.synchronize do
        keys, fetched_at = @cache[type]
        return keys if keys && fetched_at > TTL.ago

        keys = fetch(type, client)
        @cache[type] = [ keys, Time.current ]
        keys
      end
    end

    def fetch(type, client)
      client.meta_keys(type)
    rescue Client::Error => e
      Rails.logger.warn("[Pakirko] could not read meta keys for #{type}: #{e.message}")
      Set.new
    end

    def reset!
      @mutex.synchronize { @cache = {} }
    end
  end
end
