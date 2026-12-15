module Pakirko
  # Settings for Pakirko's WMS (the warehouse that stores and ships the boxes), from ENV:
  #
  #   PAKIRKO_ENABLED        "true" to send orders and sync their status
  #   PAKIRKO_BASE_URL       Merchant API, e.g. https://acceptance.wms.pakirko.hr/api/merchant/v1
  #   PAKIRKO_CLIENT_ID      OAuth client credentials from Pakirko
  #   PAKIRKO_CLIENT_SECRET
  #   PAKIRKO_WORKFLOW_ID    the "Sales Order" workflow (default 2)
  module Config
    REQUIRED = %w[PAKIRKO_BASE_URL PAKIRKO_CLIENT_ID PAKIRKO_CLIENT_SECRET].freeze

    module_function

    def enabled?
      ENV["PAKIRKO_ENABLED"] == "true" && missing.empty?
    end

    def missing
      REQUIRED.reject { |key| ENV[key].present? }
    end

    def base_url = ENV.fetch("PAKIRKO_BASE_URL").chomp("/")
    def client_id = ENV.fetch("PAKIRKO_CLIENT_ID")
    def client_secret = ENV.fetch("PAKIRKO_CLIENT_SECRET")
    def workflow_id = ENV.fetch("PAKIRKO_WORKFLOW_ID", "2")
  end
end
