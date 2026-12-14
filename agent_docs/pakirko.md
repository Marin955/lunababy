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

## Structured meta_data (auto-activates when Pakirko enables keys)

Since API change 2026.11 (2026-12-13) Pakirko supports `meta_data` on orders: named values under keys it
enables **per client**. `GET /meta-data/order` lists the keys we may use (`Pakirko::MetaData`); today it is
empty, so we send no structured data and 422s like "Your client may not access the meta key …" are avoided.
We always build these keys (`Pakirko::OrderPayload#meta_data`) and send the subset Pakirko has enabled:

| key | value |
| --- | --- |
| `shipping_method` | `dpd_standard`, `boxnow`, `dpd_cod` (the method slug) |
| `shipping_carrier` | `DPD` or `BOX NOW` |
| `cod_amount` | amount to collect, e.g. `33.40` (only cash on delivery) |
| `parcel_locker_id` | BOX NOW locker id |
| `parcel_locker_name` | BOX NOW locker name |
| `order_number` | our order number |

**To switch structured data on:** ask Pakirko to enable exactly these key names on our client. No code change
is needed; the next 10-minute sync (or a resend) starts including the enabled keys. Check what is enabled with
`bin/rails pakirko:status`. The free text below is kept regardless, as the warehouse-readable fallback.

## What the warehouse sees in the free-text fields (and why)

Pakirko accepts only its documented fields and **silently drops everything else** (`carrier`, `cod_amount`,
`parcel_locker_id`...). Until the meta keys above are enabled, the delivery details go into the free-text
fields that Pakirko stores and shows (`Pakirko::OrderPayload`):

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
| `PAKIRKO_BASE_URL` | e.g. `https://acceptance.wms.pakirko.hr/api/merchant/v1` (Pakirko gives the production URL) |
| `PAKIRKO_CLIENT_ID`, `PAKIRKO_CLIENT_SECRET` | OAuth client credentials from Pakirko |
| `PAKIRKO_WORKFLOW_ID` | optional, default `2` ("Sales Order") |

Nothing is sent without `PAKIRKO_ENABLED=true` and all three required values.

## Cancelling after "New"

`cancel!` deletes the order while `is_editable` (initial state). Afterwards the API cannot delete it; Pakirko
documents cancelling via a **transition** to the Cancelled state. If the order's `available_transitions`
offers a performable one, `cancel!` uses it automatically; our client is not granted any transitions yet, so
today it falls through to a warning in admin (call Pakirko to cancel). Ask Pakirko to grant the Cancelled
transition and it starts working with no code change.

## Limits and what to ask Pakirko for

- **Enable the meta keys** listed above (exact names), so structured data replaces the free text.
- **Grant the transition to the Cancelled state**, so we can cancel after picking starts.
- **Tracking numbers / carrier:** still not in the API, so the "shipped" email has no tracking link.
- No webhooks: status comes from the 10-minute poll (Pakirko allows 120 requests/min; each run reads at most
  40 open orders).

## Checking the connection

`bin/rails pakirko:status` prints whether it is configured, the token scopes, and the meta keys Pakirko has
enabled for each type. Sends no orders.

Tested end to end against the acceptance API on 2026-12-14 (BOX NOW card order, DPD cash on delivery, resend,
cancel, and the meta-data lookup); test data deleted afterwards.
