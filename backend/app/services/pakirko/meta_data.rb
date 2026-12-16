module Pakirko
  # Which structured meta_data keys Pakirko lets our client use, per record type
  # ("order", "order_line", "product"). Pakirko sets these up on their side as
  # patterns ("*" matches any characters) and refuses an order with any other
  # key, so we fetch and cache the patterns and send only what they allow.
  #
  # A failed lookup raises: sending the order without its locker id would look
  # fine to us and be wrong for the warehouse. OrderSync records the error and
  # the 10-minute sync tries the order again.
  module MetaData
    TTL = 10.minutes
    @cache = {}
    @mutex = Mutex.new

    module_function

    # The part of `values` (key => value) Pakirko accepts for this record type.
    def permitted(type, values, client:)
      patterns = patterns(type, client: client)
      values.select { |key, _| patterns.any? { |pattern| match?(pattern, key) } }
    end

    def patterns(type, client:)
      @mutex.synchronize do
        patterns, fetched_at = @cache[type]
        return patterns if patterns && fetched_at > TTL.ago

        patterns = client.meta_patterns(type)
        @cache[type] = [ patterns, Time.current ]
        patterns
      end
    end

    def match?(pattern, key)
      pattern.split("*", -1).map { |part| Regexp.escape(part) }.join(".*").then { |re| /\A#{re}\z/m.match?(key) }
    end

    def reset!
      @mutex.synchronize { @cache = {} }
    end
  end
end
