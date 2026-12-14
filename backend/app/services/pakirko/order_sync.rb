module Pakirko
  # Keeps an order and its copy in Pakirko's WMS in step:
  #
  #   submit!  sends a confirmed order (paid by card, or cash on delivery).
  #            Safe to repeat: Pakirko refuses a second order with the same
  #            order number, and we then look the first one up.
  #   sync!    reads Pakirko's state and moves our order forward
  #            (picking...ready -> processing, Dispatched -> shipped,
  #            Delivered -> delivered, which for cash on delivery records the
  #            payment and issues the fiscal receipt). Never moves backwards.
  #   cancel!  deletes the Pakirko order while it is still "New"; later ones
  #            have to be cancelled with Pakirko directly, which admin shows.
  module OrderSync
    # Pakirko state name => our status.
    STATE_TO_STATUS = {
      "Picking" => "processing",
      "Packing" => "processing",
      "Awaiting shipping label" => "processing",
      "Ready for shipment" => "processing",
      "Dispatched" => "shipped",
      "Delivered" => "delivered"
    }.freeze
    STATUS_STEPS = %w[confirmed processing shipped delivered].freeze
    SENDABLE_STATUSES = %w[confirmed processing].freeze

    module_function

    def sendable?(order)
      SENDABLE_STATUSES.include?(order.status) && (order.payment_paid? || order.pay_by_cash_on_delivery?)
    end

    def submit!(order, client: Client.new)
      order.reload
      return true if order.warehouse_order_id.present?
      return false unless sendable?(order)

      payload = OrderPayload.new(order)
      missing = payload.missing_skus
      if missing.any?
        record_error!(order, "Bez Pakirko SKU-a: #{missing.map(&:name_hr).join(', ')}. Upišite SKU u Paketi.")
        return false
      end

      body = payload.to_h
      allowed = MetaData.allowed("order", client: client)
      meta = payload.meta_data.slice(*allowed.to_a)
      body[:meta_data] = meta if meta.any?

      remember!(order, client.create_order(body))
    rescue Client::Error => e
      existing = e.validation? && e.errors.key?("ext_reference") && client.find_order(order.order_number)
      return remember!(order, existing) if existing

      record_error!(order, describe(e))
    end

    def sync!(order, client: Client.new)
      return if order.warehouse_order_id.blank?

      data = client.order(order.warehouse_order_id)
      state = data.dig("state", "name")
      order.update!(warehouse_state: state, warehouse_synced_at: Time.current)
      advance!(order, STATE_TO_STATUS[state], state)
    rescue Client::Error => e
      if e.not_found?
        order.update!(warehouse_state: "Obrisana u Pakirku", warehouse_synced_at: Time.current,
                      warehouse_error: "Narudžba više ne postoji u Pakirku.")
      else
        order.update!(warehouse_error: describe(e), warehouse_synced_at: Time.current)
      end
    end

    def cancel!(order, client: Client.new)
      return if order.warehouse_order_id.blank?

      data = client.order(order.warehouse_order_id)
      if data["is_editable"]
        # Still in the initial state: delete it outright.
        client.delete_order(order.warehouse_order_id)
        return order.update!(warehouse_state: "Obrisana (otkazano)", warehouse_error: nil, warehouse_synced_at: Time.current)
      end

      transition = cancel_transition(data["available_transitions"])
      if transition
        client.transition(order.warehouse_order_id, transition["id"], data: transition_data(transition, order))
        order.update!(warehouse_state: "Otkazana u Pakirku", warehouse_error: nil, warehouse_synced_at: Time.current)
      else
        # Pakirko is already fulfilling it and has not granted us a cancel transition.
        state = data.dig("state", "name")
        order.update!(warehouse_state: state, warehouse_synced_at: Time.current,
                      warehouse_error: "Narudžba je u Pakirku već \"#{state}\" i ne možemo je otkazati preko API-ja. " \
                                       "Javite Pakirku da je otkažu.")
      end
    rescue Client::Error => e
      e.not_found? ? order.update!(warehouse_state: "Obrisana u Pakirku") : order.update!(warehouse_error: describe(e))
    end

    # A performable transition into the Cancelled state whose required fields we
    # can fill (text only). Empty for us until Pakirko grants a cancel transition.
    def cancel_transition(available)
      Array(available).find do |transition|
        transition["performable"] &&
          transition.dig("to_state", "name").to_s.casecmp?("Cancelled") &&
          Array(transition["fields"]).none? { |f| f["required"] && f["supported"] && !%w[text textarea].include?(f["type"]) }
      end
    end

    def transition_data(transition, order)
      reason = order.cancellation_reason.presence || "Otkazano u web trgovini"
      Array(transition["fields"]).each_with_object({}) do |field, data|
        next unless field["supported"] && field["required"] && %w[text textarea].include?(field["type"])

        data[field["name"]] = reason
      end
    end

    def remember!(order, data)
      order.update!(warehouse_order_id: data.fetch("id"), warehouse_state: data.dig("state", "name"),
                    warehouse_sent_at: order.warehouse_sent_at || Time.current, warehouse_synced_at: Time.current,
                    warehouse_error: nil, warehouse_attempts: order.warehouse_attempts + 1)
      true
    end

    def record_error!(order, message)
      order.update!(warehouse_error: message, warehouse_attempts: order.warehouse_attempts + 1)
      false
    end

    def describe(error)
      details = error.errors.flat_map { |field, messages| Array(messages).map { |m| "#{field}: #{m}" } }
      [ error.message, *details ].uniq.join(" ").truncate(1000)
    end

    # Steps our status forward one transition at a time (as admin would), then
    # emails the customer once. Cancelled or refunded orders are left alone.
    def advance!(order, target, state)
      return if target.nil?

      from = STATUS_STEPS.index(order.status)
      to = STATUS_STEPS.index(target)
      return if from.nil? || to <= from

      ActiveRecord::Base.transaction do
        STATUS_STEPS[(from + 1)..to].each do |status|
          previous = order.status
          order.update!(status: status)
          order.order_status_transitions.create!(from_status: previous, to_status: status, note: "Pakirko: #{state}")
        end
      end

      OrderPayment.cash_collected!(order) if target == "delivered"
      OrderNotifications.status_changed(order)
    end
  end
end
