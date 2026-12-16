'use client';

import React, { useState } from 'react';
import { useTranslations } from 'next-intl';
import { formatPrice } from '@/lib/utils';
import { updateAdminBundle } from '@/services/api/admin';
import { ApiError } from '@/services/api/client';
import { useAuthStore } from '@/stores/auth-store';
import type { AdminBundle } from '@/services/api/admin';

interface AdminBundlesTableProps {
  bundles: AdminBundle[];
  onUpdated: (updated: AdminBundle) => void;
}

interface EditValues {
  price: number;
  discount_percent: number;
  active: boolean;
  warehouse_sku: string;
  /** As typed, so the field can be emptied while editing. */
  stock_quantity: string;
}

export default function AdminBundlesTable({ bundles, onUpdated }: AdminBundlesTableProps) {
  const t = useTranslations('admin.bundles');
  const token = useAuthStore((state) => state.token);
  const [editingId, setEditingId] = useState<string | null>(null);
  const [editValues, setEditValues] = useState<EditValues>({ price: 0, discount_percent: 0, active: true, warehouse_sku: '', stock_quantity: '' });
  const [saving, setSaving] = useState(false);
  const [error, setError] = useState<string | null>(null);

  function startEdit(bundle: AdminBundle) {
    setEditingId(bundle.id);
    setEditValues({
      price: bundle.original_price ?? bundle.price,
      discount_percent: bundle.discount_percent,
      active: bundle.active,
      warehouse_sku: bundle.warehouse_sku ?? '',
      stock_quantity: String(bundle.stock_quantity),
    });
    setError(null);
  }

  function computeSalePrice(): number {
    if (editValues.discount_percent > 0) {
      return Math.round(editValues.price * (100 - editValues.discount_percent) / 100);
    }
    return editValues.price;
  }

  async function saveEdit(bundle: AdminBundle) {
    if (!token || saving) return;
    const stock = editValues.stock_quantity.trim();
    if (!/^\d+$/.test(stock)) {
      setError(t('stockInvalid'));
      return;
    }
    setSaving(true);
    try {
      const payload: Record<string, unknown> = {
        active: editValues.active,
        discount_percent: editValues.discount_percent,
        warehouse_sku: editValues.warehouse_sku.trim(),
      };
      if (editValues.discount_percent > 0) {
        payload.original_price = editValues.price;
        payload.price = computeSalePrice();
      } else {
        payload.price = editValues.price;
        payload.original_price = null;
      }
      // Only when changed here: an order may have lowered the stock since this page loaded.
      if (Number(stock) !== bundle.stock_quantity) payload.stock_quantity = Number(stock);
      const updated = await updateAdminBundle(bundle.id, payload, token);
      onUpdated(updated);
      setEditingId(null);
      setError(null);
    } catch (err) {
      if (err instanceof ApiError && err.errors?.warehouse_sku) {
        setError(t('warehouseSkuTaken'));
      } else {
        const details = err instanceof ApiError && err.errors ? Object.values(err.errors).flat().join(' ') : '';
        setError(details || (err instanceof Error ? err.message : t('saveFailed')));
      }
    } finally {
      setSaving(false);
    }
  }

  return (
    <div className="overflow-x-auto">
      <table className="w-full text-sm">
        <thead>
          <tr className="border-b border-gray-200">
            <th className="text-left px-4 py-3 text-text-mid font-medium">{t('name')}</th>
            <th className="text-left px-4 py-3 text-text-mid font-medium">{t('warehouseSku')}</th>
            <th className="text-right px-4 py-3 text-text-mid font-medium">{t('price')}</th>
            <th className="text-right px-4 py-3 text-text-mid font-medium">{t('discount')}</th>
            <th className="text-right px-4 py-3 text-text-mid font-medium">{t('salePrice')}</th>
            <th className="text-right px-4 py-3 text-text-mid font-medium">{t('stock')}</th>
            <th className="text-center px-4 py-3 text-text-mid font-medium">{t('active')}</th>
            <th className="text-right px-4 py-3 text-text-mid font-medium">{t('actions')}</th>
          </tr>
        </thead>
        <tbody>
          {bundles.map((bundle) => {
            const isEditing = editingId === bundle.id;
            const basePrice = bundle.original_price ?? bundle.price;
            return (
              <tr key={bundle.id} className="border-b border-gray-50">
                <td className="px-4 py-3">
                  <div className="font-medium text-text-dark">{bundle.name_hr}</div>
                  <div className="text-xs text-text-light">{bundle.slug}</div>
                </td>

                {/* Pakirko's SKU for the box: orders with a box without one are not sent to Pakirko. */}
                <td className="px-4 py-3">
                  {isEditing ? (
                    <input
                      type="text"
                      maxLength={100}
                      value={editValues.warehouse_sku}
                      onChange={(e) => setEditValues((prev) => ({ ...prev, warehouse_sku: e.target.value }))}
                      placeholder={t('warehouseSkuPlaceholder')}
                      aria-label={t('warehouseSku')}
                      className="w-32 px-2 py-1 border border-gray-200 rounded text-sm"
                    />
                  ) : bundle.warehouse_sku ? (
                    <span className="font-mono text-text-dark">{bundle.warehouse_sku}</span>
                  ) : (
                    <span className="text-xs px-2 py-0.5 rounded-full bg-amber-100 text-amber-800">{t('warehouseSkuMissing')}</span>
                  )}
                </td>

                <td className="px-4 py-3 text-right">
                  {isEditing ? (
                    <div className="flex items-center justify-end gap-1">
                      <input
                        type="number"
                        step="1"
                        min="0"
                        value={(editValues.price / 100).toFixed(2)}
                        onChange={(e) => setEditValues((prev) => ({ ...prev, price: Math.round(Number(e.target.value) * 100) }))}
                        className="w-24 px-2 py-1 border border-gray-200 rounded text-right text-sm"
                      />
                      <span className="text-xs text-text-light">EUR</span>
                    </div>
                  ) : (
                    formatPrice(basePrice, 'hr')
                  )}
                </td>

                <td className="px-4 py-3 text-right">
                  {isEditing ? (
                    <div className="flex items-center justify-end gap-1">
                      <input
                        type="number"
                        min="0"
                        max="100"
                        value={editValues.discount_percent}
                        onChange={(e) => setEditValues((prev) => ({ ...prev, discount_percent: Math.min(100, Math.max(0, Number(e.target.value))) }))}
                        className="w-16 px-2 py-1 border border-gray-200 rounded text-right text-sm"
                      />
                      <span className="text-xs text-text-light">%</span>
                    </div>
                  ) : (
                    bundle.discount_percent > 0 ? (
                      <span className="text-xs px-2 py-0.5 rounded-full bg-red-100 text-red-700 font-medium">
                        -{bundle.discount_percent}%
                      </span>
                    ) : (
                      <span className="text-text-light">-</span>
                    )
                  )}
                </td>

                <td className="px-4 py-3 text-right">
                  {isEditing ? (
                    <span className={editValues.discount_percent > 0 ? 'text-red-600 font-semibold' : 'text-text-dark'}>
                      {formatPrice(computeSalePrice(), 'hr')}
                    </span>
                  ) : (
                    <span className={bundle.discount_percent > 0 ? 'text-red-600 font-semibold' : ''}>
                      {formatPrice(bundle.price, 'hr')}
                    </span>
                  )}
                </td>

                <td className="px-4 py-3 text-right">
                  {isEditing ? (
                    <input
                      type="number"
                      min="0"
                      step="1"
                      value={editValues.stock_quantity}
                      onChange={(e) => setEditValues((prev) => ({ ...prev, stock_quantity: e.target.value }))}
                      aria-label={t('stock')}
                      className="w-20 px-2 py-1 border border-gray-200 rounded text-right text-sm"
                    />
                  ) : (
                    <span className={bundle.stock_quantity <= 5 ? 'text-red-600 font-semibold' : ''}>{bundle.stock_quantity}</span>
                  )}
                </td>

                <td className="px-4 py-3 text-center">
                  {isEditing ? (
                    <input
                      type="checkbox"
                      checked={editValues.active}
                      onChange={(e) => setEditValues((prev) => ({ ...prev, active: e.target.checked }))}
                      className="accent-teal-deep"
                    />
                  ) : (
                    <span className={`text-xs px-2 py-0.5 rounded-full ${bundle.active ? 'bg-green-100 text-green-800' : 'bg-gray-100 text-gray-600'}`}>
                      {bundle.active ? t('yes') : t('no')}
                    </span>
                  )}
                </td>

                <td className="px-4 py-3 text-right">
                  {isEditing ? (
                    <div className="flex gap-2 justify-end">
                      <button type="button" onClick={() => saveEdit(bundle)} disabled={saving} className="text-xs text-teal-deep font-medium cursor-pointer disabled:opacity-50">
                        {saving ? '...' : t('save')}
                      </button>
                      <button type="button" onClick={() => setEditingId(null)} className="text-xs text-text-light cursor-pointer">
                        {t('cancel')}
                      </button>
                    </div>
                  ) : (
                    <button type="button" onClick={() => startEdit(bundle)} className="text-xs text-teal-deep font-medium cursor-pointer">
                      {t('edit')}
                    </button>
                  )}
                </td>
              </tr>
            );
          })}
        </tbody>
      </table>
      {error && <p role="alert" className="mt-3 text-sm text-red-600">{error}</p>}
    </div>
  );
}
