module Admin
  class OrdersController < BaseController
    VALID_TRANSITIONS = {
      "pending" => %w[confirmed cancelled],
      "confirmed" => %w[processing cancelled],
      "processing" => %w[shipped],
      "shipped" => %w[delivered],
      "delivered" => [],
      "cancelled" => [],
      "refunded" => []
    }.freeze

    def index
      scope = Order.includes(:order_items, :shipment).order(created_at: :desc)
      scope = apply_filters(scope)

      orders, meta = paginate(scope)
      render json: { data: orders.as_json(include: :order_items), meta: meta }
    end

    def show
      order = Order.includes(:order_items, :shipment, :order_status_transitions, :fiscal_receipts)
                   .find_by!(order_number: params[:order_number])

      data = order.as_json(include: [ :order_items, :shipment, :order_status_transitions ])
      render json: { data: data.merge("fiscal_receipts" => receipts_json(order)) }
    rescue ActiveRecord::RecordNotFound
      render_not_found("Order not found")
    end

    def status
      order = Order.find_by!(order_number: params[:order_number])
      new_status = params[:status]

      unless VALID_TRANSITIONS[order.status]&.include?(new_status)
        return render json: { error: "Invalid status transition from #{order.status} to #{new_status}" },
                      status: :unprocessable_entity
      end

      old_status = order.status

      ActiveRecord::Base.transaction do
        order.update!(status: new_status, **cancellation_attrs(new_status))

        order.order_status_transitions.create!(
          from_status: Order.statuses[old_status],
          to_status: Order.statuses[new_status],
          note: params[:note]
        )
      end

      # Cash on delivery: the courier collected the money, so the order is paid (and gets its receipt).
      OrderPayment.cash_collected!(order) if new_status == "delivered"
      OrderNotifications.cancel_at_warehouse(order) if new_status == "cancelled" && order.warehouse_order_id.present?

      audit_log!(action: "order.status_changed", target: order,
                 changes: { from: old_status, to: new_status })
      OrderNotifications.status_changed(order)

      render json: { data: order.reload.as_json(include: :order_status_transitions) }
    rescue ActiveRecord::RecordNotFound
      render_not_found("Order not found")
    end

    def shipment
      order = Order.find_by!(order_number: params[:order_number])

      if order.shipment.present?
        return render json: { error: "Shipment already exists for this order" }, status: :unprocessable_entity
      end

      old_status = order.status

      ActiveRecord::Base.transaction do
        shipment = order.create_shipment!(
          carrier: params[:carrier],
          tracking_number: params[:tracking_number],
          shipped_at: params[:shipped_at] || Time.current,
          estimated_delivery_at: params[:estimated_delivery_at]
        )

        order.update!(status: :shipped)

        order.order_status_transitions.create!(
          from_status: Order.statuses[old_status],
          to_status: Order.statuses["shipped"],
          note: "Shipment created with tracking: #{shipment.tracking_number}"
        )
      end

      audit_log!(action: "order.shipment_created", target: order,
                 changes: { carrier: params[:carrier], tracking_number: params[:tracking_number] })
      OrderNotifications.status_changed(order)

      render json: { data: order.reload.as_json(include: [ :shipment, :order_status_transitions ]) },
             status: :created
    rescue ActiveRecord::RecordNotFound
      render_not_found("Order not found")
    end

    # Cancels the order's receipt with a storno receipt (after a refund or a
    # cancelled paid order). Issued, sent to CIS and emailed in the background.
    def storno_receipt
      order = Order.find_by!(order_number: params[:order_number])
      receipt = order.sale_receipt
      return render json: { error: "This order has no receipt to cancel" }, status: :unprocessable_entity unless receipt
      return render json: { error: "The receipt is already cancelled" }, status: :unprocessable_entity if receipt.storno

      StornoFiscalReceiptJob.perform_later(receipt.id)
      audit_log!(action: "order.receipt_storno", target: order, changes: { receipt: receipt.number })
      render json: { data: { queued: true } }, status: :accepted
    rescue ActiveRecord::RecordNotFound
      render_not_found("Order not found")
    end

    def receipt_pdf
      order = Order.find_by!(order_number: params[:order_number])
      receipt = order.fiscal_receipts.find(params[:receipt_id])
      pdf = Fiscal::ReceiptPdf.new(receipt)
      send_data pdf.render, filename: pdf.filename, type: "application/pdf", disposition: "attachment"
    rescue ActiveRecord::RecordNotFound
      render_not_found("Receipt not found")
    end

    # Sends the order to Pakirko now (after fixing a missing SKU, say) and
    # returns it with the outcome; the 10-minute sync would also pick it up.
    def warehouse_submit
      order = Order.find_by!(order_number: params[:order_number])
      return warehouse_unavailable unless Pakirko::Config.enabled?
      unless Pakirko::OrderSync.sendable?(order)
        return render json: { error: "Only confirmed orders that are paid or cash on delivery go to Pakirko" },
                      status: :unprocessable_entity
      end

      Pakirko::OrderSync.submit!(order)
      audit_log!(action: "order.warehouse_submit", target: order,
                 changes: { warehouse_order_id: order.reload.warehouse_order_id, error: order.warehouse_error })
      render json: { data: order.as_json(include: [ :order_items, :shipment, :order_status_transitions ]) }
    rescue ActiveRecord::RecordNotFound
      render_not_found("Order not found")
    end

    # Reads the order's state in Pakirko now and moves our status forward.
    def warehouse_sync
      order = Order.find_by!(order_number: params[:order_number])
      return warehouse_unavailable unless Pakirko::Config.enabled?
      return render json: { error: "The order is not in Pakirko yet" }, status: :unprocessable_entity if order.warehouse_order_id.blank?

      Pakirko::OrderSync.sync!(order)
      render json: { data: order.reload.as_json(include: [ :order_items, :shipment, :order_status_transitions ]) }
    rescue ActiveRecord::RecordNotFound
      render_not_found("Order not found")
    end

    private

    def warehouse_unavailable
      render json: { error: "Pakirko is not configured (PAKIRKO_* settings)" }, status: :service_unavailable
    end

    def receipts_json(order)
      order.fiscal_receipts.sort_by(&:issued_at).map do |r|
        r.as_json(only: %i[id kind number status jir zki total payment_code issued_at fiscalized_at emailed_at
                           attempts last_error environment late_delivery]).merge("number" => r.number)
      end
    end

    def apply_filters(scope)
      scope = scope.where(status: params[:status]) if params[:status].present?

      if params[:date_from].present?
        scope = scope.where("orders.created_at >= ?", Time.zone.parse(params[:date_from]).beginning_of_day)
      end

      if params[:date_to].present?
        scope = scope.where("orders.created_at <= ?", Time.zone.parse(params[:date_to]).end_of_day)
      end

      if params[:search].present?
        search = "%#{params[:search]}%"
        scope = scope.where("order_number ILIKE :q OR customer_email ILIKE :q", q: search)
      end

      scope
    end

    def cancellation_attrs(new_status)
      return {} unless new_status == "cancelled"

      { cancellation_reason: params[:cancellation_reason] }
    end
  end
end
