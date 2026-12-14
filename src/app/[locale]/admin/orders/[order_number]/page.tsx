'use client';

import React, { useState, useEffect } from 'react';
import { useLocale, useTranslations } from 'next-intl';
import { formatPrice } from '@/lib/utils';
import { useParams } from 'next/navigation';
import { useAuthStore } from '@/stores/auth-store';
import { fetchAdminOrder, updateOrderStatus, createShipment, warehouseSubmit, warehouseSync } from '@/services/api/admin';
import { ApiError } from '@/services/api/client';
import AdminGuard from '@/components/auth/AdminGuard';
import AdminNav from '@/components/admin/AdminNav';
import OrderDetail from '@/components/orders/OrderDetail';
import StatusTransitionButton from '@/components/admin/StatusTransitionButton';
import CreateShipmentForm from '@/components/admin/CreateShipmentForm';
import FiscalReceipts from '@/components/admin/FiscalReceipts';
import type { AdminFiscalReceipt } from '@/services/api/admin';
import type { Order } from '@/types';
import { providerLabel } from '@/components/checkout/pickup/providers';

function OrderDetailContent() {
  const t = useTranslations('admin.orders');
  const params = useParams();
  const orderNumber = params.order_number as string;
  const token = useAuthStore((state) => state.token);

  const [order, setOrder] = useState<AdminOrder | null>(null);
  const [loading, setLoading] = useState(true);

  const [reloadKey, setReloadKey] = useState(0);

  useEffect(() => {
    if (!token || !orderNumber) return;
    fetchAdminOrder(orderNumber, token)
      .then((raw) => setOrder((prev) => normalizeAdminOrder(raw, prev)))
      .catch(() => {})
      .finally(() => setLoading(false));
  }, [token, orderNumber, reloadKey]);

  async function handleStatusChange(newStatus: string) {
    if (!token || !orderNumber) return;
    const updated = await updateOrderStatus(orderNumber, newStatus, token);
    setOrder((prev) => normalizeAdminOrder(updated, prev));
  }

  async function handleShipment(carrier: string, trackingNumber: string) {
    if (!token || !orderNumber) return;
    const updated = await createShipment(orderNumber, { carrier, tracking_number: trackingNumber }, token);
    setOrder((prev) => normalizeAdminOrder(updated, prev));
  }

  if (loading) {
    return <div className="animate-pulse h-64 bg-gray-100 rounded-[--radius-md]" />;
  }

  if (!order) {
    return <p className="text-text-mid">{t('orderNotFound')}</p>;
  }

  return (
    <>
      <div className="flex items-center justify-between mb-6">
        <h1 className="font-heading text-2xl font-semibold text-text-dark">
          {t('orderDetail')}: {order.order_number}
        </h1>
        <StatusTransitionButton currentStatus={order.status} onTransition={handleStatusChange} />
      </div>

      <div className="grid grid-cols-1 lg:grid-cols-3 gap-6">
        <div className="lg:col-span-2">
          <div className="bg-white rounded-[--radius-lg] shadow-sm p-6">
            <OrderDetail order={order} locale="hr" />
          </div>
        </div>
        <div className="space-y-6">
          <AdminCustomerNote note={order.note} />
          {token && (
            <AdminWarehouse
              order={order}
              token={token}
              onUpdated={(updated) => setOrder((prev) => normalizeAdminOrder(updated, prev))}
            />
          )}
          <AdminCashOnDelivery order={order} />
          {token && (
            <FiscalReceipts
              orderNumber={order.order_number}
              receipts={order.fiscal_receipts ?? []}
              token={token}
              onChanged={() => setReloadKey((k) => k + 1)}
            />
          )}
          <AdminPickupPoint order={order} />
          {!order.shipment && (order.status === 'processing' || order.status === 'confirmed') && (
            <div className="bg-white rounded-[--radius-lg] shadow-sm p-6">
              <CreateShipmentForm onSubmit={handleShipment} />
            </div>
          )}
        </div>
      </div>
    </>
  );
}

// The admin API returns raw order columns (order_items, shipping_*,
// pickup_point_*) rather than the public OrderSerializer shape, and the
// status/shipment endpoints leave out the items. Map it to `Order` here,
// keeping what the previous response had.
type AdminOrder = Order & {
  order_items?: Order['items'];
  shipping_first_name?: string;
  shipping_last_name?: string;
  shipping_street?: string;
  shipping_city?: string;
  shipping_postal_code?: string;
  shipping_phone?: string;
  shipping_company?: string | null;
  pickup_point_provider?: string | null;
  pickup_point_id?: string | null;
  pickup_point_name?: string | null;
  pickup_point_address?: string | null;
  fiscal_receipts?: AdminFiscalReceipt[];
  warehouse_order_id?: number | null;
  warehouse_state?: string | null;
  warehouse_sent_at?: string | null;
  warehouse_synced_at?: string | null;
  warehouse_error?: string | null;
};

function normalizeAdminOrder(raw: Order, prev?: AdminOrder | null): AdminOrder {
  const order = raw as AdminOrder;
  return {
    ...prev,
    ...order,
    items: order.items ?? order.order_items ?? prev?.items ?? [],
    shipping_address:
      order.shipping_address ??
      (order.shipping_street !== undefined
        ? {
            first_name: order.shipping_first_name ?? '',
            last_name: order.shipping_last_name ?? '',
            street: order.shipping_street ?? '',
            city: order.shipping_city ?? '',
            postal_code: order.shipping_postal_code ?? '',
            phone: order.shipping_phone ?? '',
            company: order.shipping_company ?? null,
          }
        : prev?.shipping_address) ??
      ({} as Order['shipping_address']),
    shipment: order.shipment !== undefined ? order.shipment : prev?.shipment ?? null,
  };
}

// The order's copy in Pakirko (the warehouse): its state there, any problem
// sending it (e.g. a box without a Pakirko SKU), and buttons to send or refresh
// now instead of waiting for the 10-minute sync.
function AdminWarehouse({ order, token, onUpdated }: { order: AdminOrder; token: string; onUpdated: (o: Order) => void }) {
  const t = useTranslations('admin.orders.warehouse');
  const locale = useLocale();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const sent = Boolean(order.warehouse_order_id);
  const sendable =
    (order.status === 'confirmed' || order.status === 'processing') &&
    (order.payment_status === 'paid' || order.payment_method === 'cash_on_delivery');
  if (!sent && !sendable && !order.warehouse_error) return null;

  async function run(action: typeof warehouseSubmit) {
    setBusy(true);
    setError(null);
    try {
      onUpdated(await action(order.order_number, token));
    } catch (err) {
      setError(err instanceof ApiError || err instanceof Error ? err.message : t('failed'));
    } finally {
      setBusy(false);
    }
  }

  const time = (value?: string | null) =>
    value ? new Date(value).toLocaleString(locale === 'en' ? 'en-GB' : 'hr-HR', { dateStyle: 'short', timeStyle: 'short' }) : null;

  return (
    <section className="bg-white rounded-[--radius-lg] shadow-sm p-6">
      <h2 className="font-heading text-lg font-semibold text-text-dark mb-3">{t('title')}</h2>
      {sent ? (
        <dl className="space-y-1 text-sm">
          <div className="flex justify-between gap-4">
            <dt className="text-text-mid">{t('state')}</dt>
            <dd className="font-medium text-text-dark text-right">{order.warehouse_state ?? '-'}</dd>
          </div>
          <div className="flex justify-between gap-4">
            <dt className="text-text-mid">{t('id')}</dt>
            <dd className="text-text-dark">SO-{order.warehouse_order_id}</dd>
          </div>
          <div className="flex justify-between gap-4">
            <dt className="text-text-mid">{t('sentAt')}</dt>
            <dd className="text-text-dark">{time(order.warehouse_sent_at)}</dd>
          </div>
          {order.warehouse_synced_at && (
            <div className="flex justify-between gap-4">
              <dt className="text-text-mid">{t('syncedAt')}</dt>
              <dd className="text-text-dark">{time(order.warehouse_synced_at)}</dd>
            </div>
          )}
        </dl>
      ) : (
        <p className="text-sm text-text-mid">{t('notSent')}</p>
      )}
      {order.warehouse_error && (
        <p role="alert" className="mt-3 rounded-[--radius-sm] bg-amber-50 border border-amber-200 p-3 text-sm text-amber-900 break-words">
          {order.warehouse_error}
        </p>
      )}
      {error && <p role="alert" className="mt-3 text-sm text-red-600 break-words">{error}</p>}
      <div className="mt-4">
        {sent ? (
          <button type="button" disabled={busy} onClick={() => run(warehouseSync)}
            className="inline-flex min-h-10 items-center rounded-[--radius-md] border-2 border-teal-deep px-4 py-2 text-sm font-semibold text-text-dark hover:bg-teal-pale cursor-pointer disabled:opacity-50">
            {busy ? '…' : t('refresh')}
          </button>
        ) : sendable ? (
          <button type="button" disabled={busy} onClick={() => run(warehouseSubmit)}
            className="inline-flex min-h-10 items-center rounded-[--radius-md] bg-teal-deep px-4 py-2 text-sm font-semibold text-white hover:bg-teal-ink-hover cursor-pointer disabled:opacity-50">
            {busy ? '…' : t('send')}
          </button>
        ) : null}
      </div>
    </section>
  );
}

// The customer's "Napomena" from checkout, e.g. delivery instructions.
function AdminCustomerNote({ note }: { note: string | null | undefined }) {
  const t = useTranslations('admin.orders');
  if (!note?.trim()) return null;

  return (
    <section className="bg-lavender-pale border border-lavender-light rounded-[--radius-lg] p-6">
      <h2 className="font-heading text-lg font-semibold text-text-dark mb-2">{t('customerNote')}</h2>
      <p className="text-base text-text-dark whitespace-pre-line break-words">{note}</p>
    </section>
  );
}

function AdminCashOnDelivery({ order }: { order: AdminOrder }) {
  const t = useTranslations('admin.orders');
  const locale = useLocale();
  if (order.payment_method !== 'cash_on_delivery') return null;

  const paid = order.payment_status === 'paid';
  return (
    <section className="bg-amber-50 border border-amber-200 rounded-[--radius-lg] p-6">
      <h2 className="font-heading text-lg font-semibold text-text-dark mb-1">{t('cod.title')}</h2>
      <p className="text-base text-text-dark">
        {paid ? t('cod.collected') : t('cod.collect', { total: formatPrice(order.total, locale) })}
      </p>
    </section>
  );
}

function AdminPickupPoint({ order }: { order: AdminOrder }) {
  const t = useTranslations('checkout.pickup');
  const point =
    order.pickup_point ??
    (order.pickup_point_id
      ? {
          provider: order.pickup_point_provider ?? '',
          id: order.pickup_point_id,
          name: order.pickup_point_name ?? order.pickup_point_id,
          address: order.pickup_point_address ?? null,
        }
      : null);
  if (!point) return null;

  return (
    <section className="bg-white rounded-[--radius-lg] shadow-sm p-6">
      <h2 className="font-heading text-lg font-semibold text-text-dark mb-3">
        {t('selected', { provider: providerLabel(point.provider) })}
      </h2>
      <p className="text-base text-text-dark">{point.name}</p>
      {point.address && <p className="text-sm text-text-mid">{point.address}</p>}
      <p className="text-sm text-text-mid mt-1">{t('code', { code: point.id })}</p>
    </section>
  );
}

export default function AdminOrderDetailPage() {
  return (
    <div className="max-w-7xl mx-auto px-6 py-12">
      <AdminGuard>
        <AdminNav />
        <OrderDetailContent />
      </AdminGuard>
    </div>
  );
}
