module Fiscal
  # The payment method code on the receipt (NacinPlac).
  #   cash on delivery          -> G (cash, collected by the courier)
  #   Stripe card / Apple Pay /
  #   Google Pay / Link card    -> K (card)
  #   other Stripe methods      -> O (PayPal, Revolut Pay, ...)
  module PaymentCode
    module_function

    def for(order)
      return "G" if order.pay_by_cash_on_delivery?
      return "K" if order.stripe_payment_intent_id.blank?

      stripe_type(order) == "card" ? "K" : "O"
    end

    def stripe_type(order)
      intent = Stripe::PaymentIntent.retrieve(id: order.stripe_payment_intent_id, expand: [ "latest_charge" ])
      intent.latest_charge&.payment_method_details&.type
    rescue Stripe::StripeError => e
      Rails.logger.warn("[Fiscal] could not read the payment method of #{order.order_number}: #{e.message}; using card")
      "card"
    end
  end
end
