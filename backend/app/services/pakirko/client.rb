require "net/http"

module Pakirko
  # Pakirko's Merchant API (OAuth client credentials, JSON). Only the calls the
  # shop uses: create an order, read it, find it by our order number, list the
  # sales orders and delete one that is still "New" (the API cannot cancel an
  # order once picking has started; our client has no transition scope).
  class Client
    class Error < StandardError
      attr_reader :status, :errors

      def initialize(message, status: nil, errors: {})
        super(message)
        @status = status
        @errors = errors || {}
      end

      def not_found? = status == 404
      def validation? = status == 422
    end

    TOKEN_MUTEX = Mutex.new
    @token = nil
    @token_expires_at = nil

    class << self
      attr_accessor :token, :token_expires_at
    end

    def initialize(base_url: Config.base_url, timeout: 15)
      @base = URI(base_url)
      @timeout = timeout
    end

    def create_order(payload)
      request(:post, "/workflows/#{Config.workflow_id}/orders", payload).fetch("data")
    end

    def order(id)
      request(:get, "/orders/#{id}").fetch("data")
    end

    def find_order(ext_reference)
      request(:get, "/orders", query: { ext_reference: ext_reference }).fetch("data").first
    end

    def delete_order(id)
      request(:delete, "/orders/#{id}")
      true
    end

    # Moves the order to another workflow state (e.g. cancel it after picking
    # started). Needs a transition the client is allowed to perform.
    def transition(order_id, transition_id, data: {})
      request(:post, "/orders/#{order_id}/transitions/#{transition_id}", { data: data }).fetch("data", {})
    end

    # The meta_data keys this client may use on a record type ("order",
    # "order_line", "product"), as patterns where "*" matches any characters.
    # (The response's "keys" are only the ones our records already have, so a
    # new account has none there: they do not say what is allowed.)
    def meta_patterns(type)
      request(:get, "/meta-data/#{type}").dig("data", "patterns").to_a.map(&:to_s)
    rescue Error => e
      raise unless e.not_found? # an older deployment without the endpoint: no keys

      []
    end

    private

    def request(method, path, body = nil, query: nil, retried: false)
      uri = URI("#{@base}#{path}")
      uri.query = URI.encode_www_form(query) if query
      req = { get: Net::HTTP::Get, post: Net::HTTP::Post, delete: Net::HTTP::Delete }.fetch(method).new(uri)
      req["Authorization"] = "Bearer #{access_token}"
      req["Accept"] = "application/json"
      if body
        req["Content-Type"] = "application/json"
        req.body = body.to_json
      end

      response = http(uri).request(req)
      if response.code == "401" && !retried
        self.class.token = nil
        return request(method, path, body, query: query, retried: true)
      end
      parse(response)
    rescue Timeout::Error, SocketError, SystemCallError, OpenSSL::SSL::SSLError, Net::HTTPBadResponse => e
      raise Error, "Pakirko unreachable: #{e.class}: #{e.message}"
    end

    def parse(response)
      json = response.body.present? ? JSON.parse(response.body) : {}
      return json if response.is_a?(Net::HTTPSuccess)

      raise Error.new(json["message"].presence || "HTTP #{response.code}",
                      status: response.code.to_i, errors: json["errors"])
    rescue JSON::ParserError
      raise Error.new("HTTP #{response.code}: not JSON", status: response.code.to_i)
    end

    # Tokens last an hour; share one per process and renew it a minute early.
    def access_token
      TOKEN_MUTEX.synchronize do
        if self.class.token.nil? || self.class.token_expires_at <= 1.minute.from_now
          uri = URI("#{@base}/oauth/token")
          req = Net::HTTP::Post.new(uri, "Content-Type" => "application/json", "Accept" => "application/json")
          req.body = { grant_type: "client_credentials", client_id: Config.client_id,
                       client_secret: Config.client_secret }.to_json
          data = parse(http(uri).request(req))
          self.class.token = data.fetch("access_token")
          self.class.token_expires_at = Time.current + data.fetch("expires_in", 3600).to_i.seconds
        end
        self.class.token
      end
    end

    def http(uri)
      Net::HTTP.new(uri.host, uri.port).tap do |h|
        h.use_ssl = uri.scheme == "https"
        h.open_timeout = @timeout
        h.read_timeout = @timeout
      end
    end
  end
end
