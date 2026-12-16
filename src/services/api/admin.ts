import { api } from './client';
import type { AdminDashboard, AdminProduct, Order, PaginatedResponse, Bundle } from '@/types';

// Dashboard
export async function fetchDashboard(token: string): Promise<AdminDashboard> {
  const res = await api.get<{ data: AdminDashboard }>('/admin/dashboard', { token });
  return res.data;
}

// Orders
export async function fetchAdminOrders(
  params: { page?: number; status?: string; search?: string },
  token: string
): Promise<PaginatedResponse<Order>> {
  const query = new URLSearchParams();
  if (params.page) query.set('page', String(params.page));
  if (params.status) query.set('status', params.status);
  if (params.search) query.set('search', params.search);
  return api.get<PaginatedResponse<Order>>(`/admin/orders?${query}`, { token });
}

export async function fetchAdminOrder(orderNumber: string, token: string): Promise<Order> {
  const res = await api.get<{ data: Order }>(`/admin/orders/${orderNumber}`, { token });
  return res.data;
}

export async function updateOrderStatus(
  orderNumber: string,
  status: string,
  token: string
): Promise<Order> {
  const res = await api.patch<{ data: Order }>(
    `/admin/orders/${orderNumber}/status`,
    { status },
    { token }
  );
  return res.data;
}

export async function createShipment(
  orderNumber: string,
  data: { carrier: string; tracking_number: string },
  token: string
): Promise<Order> {
  const res = await api.post<{ data: Order }>(
    `/admin/orders/${orderNumber}/shipment`,
    data,
    { token }
  );
  return res.data;
}

// Products
export async function fetchAdminProducts(token: string): Promise<AdminProduct[]> {
  const res = await api.get<{ data: AdminProduct[] }>('/admin/products', { token });
  return res.data;
}

export async function fetchAdminProduct(id: string, token: string): Promise<AdminProduct> {
  const res = await api.get<{ data: AdminProduct }>(`/admin/products/${id}`, { token });
  return res.data;
}

export async function updateAdminProduct(
  id: string,
  data: Partial<Pick<AdminProduct, 'name_hr' | 'name_en' | 'description_hr' | 'description_en' | 'stock_quantity' | 'low_stock_threshold' | 'active'>>,
  token: string
): Promise<AdminProduct> {
  const res = await api.patch<{ data: AdminProduct }>(`/admin/products/${id}`, { product: data }, { token });
  return res.data;
}

export async function adjustProductStock(
  id: string,
  adjustment: number,
  reason: string,
  token: string
): Promise<{ id: string; stock_quantity: number; previous_stock: number; adjustment: number }> {
  const res = await api.post<{ data: { id: string; stock_quantity: number; previous_stock: number; adjustment: number } }>(
    `/admin/products/${id}/adjust_stock`,
    { adjustment, reason },
    { token }
  );
  return res.data;
}

// Bundles
interface AdminBundle {
  id: string;
  slug: string;
  name_hr: string;
  name_en: string;
  price: number;
  original_price: number | null;
  discount_percent: number;
  /** Packed boxes ready to sell. */
  stock_quantity: number;
  /** Pakirko's SKU for the box; null until Pakirko assigns one. */
  warehouse_sku: string | null;
  active: boolean;
  badge: string | null;
  category: string;
  image_path: string | null;
  items: { product_id: string; name_hr: string; name_en: string; quantity: number; stock_quantity: number }[];
}

export async function fetchAdminBundles(token: string): Promise<AdminBundle[]> {
  const res = await api.get<{ data: AdminBundle[] }>('/admin/bundles', { token });
  return res.data;
}

export async function updateAdminBundle(
  id: string,
  data: Partial<Pick<AdminBundle, 'price' | 'original_price' | 'discount_percent' | 'active' | 'warehouse_sku' | 'stock_quantity'>>,
  token: string
): Promise<AdminBundle> {
  const res = await api.patch<{ data: AdminBundle }>(`/admin/bundles/${id}`, data, { token });
  return res.data;
}

// Promo Codes
interface AdminPromoCode {
  id: string;
  code: string;
  discount_type: 'percentage' | 'fixed' | 'free_shipping';
  value: number;
  min_order_amount: number | null;
  max_uses: number | null;
  current_uses: number;
  active: boolean;
  expires_at: string | null;
}

export async function fetchAdminPromoCodes(token: string): Promise<AdminPromoCode[]> {
  const res = await api.get<{ data: AdminPromoCode[] }>('/admin/promo_codes', { token });
  return res.data;
}

export async function createAdminPromoCode(
  data: Omit<AdminPromoCode, 'id' | 'current_uses'>,
  token: string
): Promise<AdminPromoCode> {
  const res = await api.post<{ data: AdminPromoCode }>('/admin/promo_codes', data, { token });
  return res.data;
}

export async function updateAdminPromoCode(
  id: string,
  data: Partial<AdminPromoCode>,
  token: string
): Promise<AdminPromoCode> {
  const res = await api.patch<{ data: AdminPromoCode }>(`/admin/promo_codes/${id}`, data, { token });
  return res.data;
}

export type { AdminBundle, AdminPromoCode };

export interface AdminFiscalReceipt {
  id: string;
  kind: 'sale' | 'storno';
  number: string;
  status: 'pending' | 'fiscalized';
  jir: string | null;
  zki: string;
  total: number; // cents, negative for a storno
  payment_code: string;
  issued_at: string;
  fiscalized_at: string | null;
  emailed_at: string | null;
  attempts: number;
  last_error: string | null;
  environment: 'test' | 'production';
  late_delivery: boolean;
}

export async function stornoReceipt(orderNumber: string, token: string): Promise<void> {
  await api.post(`/admin/orders/${orderNumber}/storno_receipt`, {}, { token });
}

// Pakirko (the warehouse): send the order now, or read its state there now.
export async function warehouseSubmit(orderNumber: string, token: string): Promise<Order> {
  const res = await api.post<{ data: Order }>(`/admin/orders/${orderNumber}/warehouse_submit`, {}, { token });
  return res.data;
}

export async function warehouseSync(orderNumber: string, token: string): Promise<Order> {
  const res = await api.post<{ data: Order }>(`/admin/orders/${orderNumber}/warehouse_sync`, {}, { token });
  return res.data;
}

// The admin API needs the bearer token, so the PDF is fetched and saved from a blob.
export async function downloadReceiptPdf(orderNumber: string, receipt: AdminFiscalReceipt, token: string) {
  const base = process.env.NEXT_PUBLIC_API_URL || 'http://localhost:3001';
  const res = await fetch(`${base}/admin/orders/${orderNumber}/receipts/${receipt.id}`, {
    headers: { Authorization: `Bearer ${token}` },
  });
  if (!res.ok) throw new Error(`Receipt download failed (${res.status})`);
  const url = URL.createObjectURL(await res.blob());
  const link = document.createElement('a');
  link.href = url;
  link.download = `racun-${receipt.number.replaceAll('/', '-')}.pdf`;
  link.click();
  URL.revokeObjectURL(url);
}
