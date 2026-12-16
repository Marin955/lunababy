# Pakirko (warehouse) integration

Pakirko stores the gift boxes and ships them with DPD or BOX NOW. The shop sends each confirmed order to
Pakirko's WMS (Merchant API, `backend/app/services/pakirko/`) and reads the order's progress back.

## Flow

1. **Send:** a card order is sent once Stripe confirms the payment, a cash-on-delivery order as soon as it
   is placed (`OrderPayment` → `SubmitWarehouseOrderJob` → `Pakirko::OrderSync.submit!`).
   Pakirko's id is stored in `orders.warehouse_order_id`; sending twice is harmless (Pakirko refuses a second
   order with the same order number and we look the first one up).
2. **Retry and sync:** `SyncWarehouseOrdersJob` (every 10 min, `config/recurring.yml`) sends confirmed orders
   that did not get through, then reads the state of open orders and moves ours forward, never backwards:

   | Pakirko state | Our status |
   | --- | --- |
   | New | confirmed (unchanged) |
   | Picking, Packing, Awaiting shipping label, Ready for shipment | processing |
   | Dispatched | shipped |
   | Delivered | delivered (cash on delivery: marked paid, fiscal receipt issued) |
   | On hold, Cancelled | shown in admin only |

   Each change is recorded as a status transition ("Pakirko: Dispatched") and emails the customer once.
3. **Cancel:** cancelling an order in admin deletes it in Pakirko while it is still "New". Later, our API
   client cannot cancel it (no `orders:transition` scope); admin shows a warning to cancel it with Pakirko.
4. **Admin:** the order page has a Pakirko panel (state, SO number, errors, "Pošalji u Pakirko" /
   "Osvježi stanje") and shows the customer's note. The box list has a **Pakirko SKU** column.

## Order lines: one per box, by Pakirko's SKU

Pakirko stocks the finished boxes and assigns each one a SKU. Enter it in **Admin → Paketi → Uredi →
Pakirko SKU**. An order containing a box without a SKU is not sent; its Pakirko panel says which box, and the
10-minute sync sends it once the SKU is filled in. Lines carry the box price and the box name (line remark).

The shop counts packed boxes too (**Zaliha** in Admin → Paketi), separately from Pakirko: their API only lets us
read inventory and nothing syncs the two. When boxes are delivered to Pakirko, update both.

## Structured meta_data

Orders carry `meta_data`: named values under keys Pakirko enables **per client**. `GET /meta-data/order`
returns `patterns` (the keys we may use, `*` is a wildcard) and `keys` (only the ones our orders already have;
do not use it to decide what is allowed). `Pakirko::MetaData` caches the patterns for 10 minutes and
`Pakirko::OrderPayload#meta_data` builds the values; only allowed keys are sent, because Pakirko refuses an
order with any other. Enabled on our live client, in the format Pakirko gave us (v2, 2026-12-16):

| key | what we send |
| --- | --- |
| `shippingMethod` | `"box-now"` or `"dpd"` |
| `boxNowLocationId` | number: the BOX NOW locker id from their map widget, e.g. `9328` (BOX NOW orders only) |
| `paymentMethod` | `"stripe"` (card) or `"cod"` |
| `codAmount` | number: euros to collect, e.g. `33.4` (cash on delivery only) |

`shippingMethod` must be one of: box-now, dpd, gls, pakirko. `paymentMethod` must be one of: bacs, cheque, cod,
corvuspay, erste, gift_card, manual, monri, paypal, prepaid, shopify_payments, stripe. The API does not check the values: it also stored `"card"` and a locker id sent as text.

If the allowed keys cannot be read, the order is not sent without them: the error shows on the order page and
the 10-minute sync tries again.

## What the warehouse sees in the free-text fields (and why)

Pakirko accepts only its documented fields and **silently drops everything else**. So besides
the meta data above, the delivery details are also written into the free-text fields that Pakirko stores and
shows (`Pakirko::OrderPayload`):

| Pakirko field (limit) | Content |
| --- | --- |
| order `remark` (255) | `BOX NOW paketomat 9328 \| PLAĆENO ONLINE, ne naplaćivati \| Napomena: …` or `DPD POUZEĆE \| NAPLATITI POUZEĆEM: 33,40 EUR \| …` |
| customer | name, email, phone (BOX NOW sends the pickup code to these); `ext_reference` `user-<id>` or `email-<address>` |
| shipping address | DPD: the customer's address. BOX NOW: the **locker's** address |
| `address_line_2` (255) | DPD: `n/p <recipient>, <company>` (addresses have no name field). BOX NOW: `BOX NOW 9328: <locker name>` |
| shipping address `remark` (500) | locker id/name/address, recipient with phone and email, cash to collect, the full customer note |
| billing address | the customer's own address |
| line `remark` (255) | box name |

Pakirko's order total is the sum of the lines (no shipping), which is why the amount to collect on delivery is
written out in the remarks.

## Configuration (Render)

| Variable | Value |
| --- | --- |
| `PAKIRKO_ENABLED` | `true` |
| `PAKIRKO_BASE_URL` | live `https://wms.pakirko.hr/api/merchant/v1`, test `https://acceptance.wms.pakirko.hr/api/merchant/v1` |
| `PAKIRKO_CLIENT_ID`, `PAKIRKO_CLIENT_SECRET` | OAuth client credentials from Pakirko; live and test have separate ones |
| `PAKIRKO_WORKFLOW_ID` | optional, default `2` ("Sales Order") |

Nothing is sent without `PAKIRKO_ENABLED=true` and all three required values.

## Cancelling after "New"

`cancel!` deletes the order while `is_editable` (initial state). Afterwards the API cannot delete it; Pakirko
documents cancelling via a **transition** to the Cancelled state. If the order's `available_transitions`
offers a performable one, `cancel!` uses it automatically; our client is not granted any transitions yet, so
today it falls through to a warning in admin (call Pakirko to cancel). Ask Pakirko to grant the Cancelled
transition and it starts working with no code change.

## Limits and what to ask Pakirko for

- **Grant the transition to the Cancelled state**, so we can cancel after picking starts.
- **Tracking numbers / carrier:** still not in the API, so the "shipped" email has no tracking link.
- No webhooks: status comes from the 10-minute poll (Pakirko allows 120 requests/min; each run reads at most
  40 open orders).

## Checking the connection

`bin/rails pakirko:status` prints whether it is configured and the meta keys Pakirko has
enabled for each type. Sends no orders.

Tested end to end against the acceptance API on 2026-12-14 (BOX NOW card order, DPD cash on delivery, resend,
cancel, and the meta-data lookup); test data deleted afterwards. On 2026-12-16 the live
API accepted and stored `shippingMethod`, `boxNowLocationId` and `paymentMethod` on a BOX NOW test order; the DPD and
cash-on-delivery values have not been tried on the live API yet.
