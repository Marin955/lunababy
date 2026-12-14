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

## What the warehouse sees (and why)

Pakirko accepts only its documented fields and **silently drops everything else** (`carrier`, `cod_amount`,
`parcel_locker_id`...). `meta_data` keys must be enabled per client by Pakirko, and none are. So the delivery
details go into the free-text fields that Pakirko stores and shows (`Pakirko::OrderPayload`):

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

## Limits and what to ask Pakirko for later

- **meta_data keys** (e.g. `delivery_method`, `parcel_locker_id`, `cod_amount`): would replace the free text.
- **Tracking numbers / carrier:** not in the API, so the "shipped" email has no tracking link.
- **`orders:transition` scope:** to cancel orders after picking has started.
- No webhooks: status comes from the 10-minute poll (Pakirko allows 120 requests/min; each run reads at most
  40 open orders).

Tested end to end against the acceptance API on 2026-12-14 (BOX NOW card order, DPD cash on delivery,
resend, cancel); test data deleted afterwards.
