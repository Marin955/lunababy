'use client';

import React, { useState } from 'react';
import { useLocale, useTranslations } from 'next-intl';
import { formatPrice } from '@/lib/utils';
import { downloadReceiptPdf, stornoReceipt } from '@/services/api/admin';
import type { AdminFiscalReceipt } from '@/services/api/admin';

interface FiscalReceiptsProps {
  orderNumber: string;
  receipts: AdminFiscalReceipt[];
  token: string;
  /** Called after a storno was queued, to reload the order. */
  onChanged: () => void;
}

// The order's fiscal receipts: number, JIR, PDF download, and the storno button.
export default function FiscalReceipts({ orderNumber, receipts, token, onChanged }: FiscalReceiptsProps) {
  const t = useTranslations('admin.orders.receipts');
  const locale = useLocale();
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const sale = receipts.find((r) => r.kind === 'sale');
  const cancelled = receipts.some((r) => r.kind === 'storno');

  async function handleStorno() {
    if (!window.confirm(t('stornoConfirm'))) return;
    setBusy(true);
    setError(null);
    try {
      await stornoReceipt(orderNumber, token);
      setTimeout(onChanged, 1500);
    } catch (err) {
      setError(err instanceof Error ? err.message : String(err));
    } finally {
      setBusy(false);
    }
  }

  return (
    <section className="bg-white rounded-[--radius-lg] shadow-sm p-6">
      <h2 className="font-heading text-lg font-semibold text-text-dark mb-3">{t('title')}</h2>
      {receipts.length === 0 && <p className="text-sm text-text-mid">{t('none')}</p>}
      <ul className="space-y-4">
        {receipts.map((r) => (
          <li key={r.id} className="text-sm">
            <p className="font-semibold text-text-dark">
              {r.kind === 'storno' ? t('storno') : t('sale')} {r.number} · {formatPrice(r.total, locale)}
              {r.environment === 'test' && <span className="ml-2 text-amber-700">({t('testEnv')})</span>}
            </p>
            {r.status === 'fiscalized' ? (
              <p className="text-text-mid break-all">JIR: {r.jir}</p>
            ) : (
              <p className="text-amber-700">
                {t('pending', { attempts: r.attempts })}
                {r.last_error && <span className="block break-all text-text-mid">{r.last_error}</span>}
              </p>
            )}
            <p className="text-text-mid break-all">ZKI: {r.zki}</p>
            <button
              type="button"
              onClick={() => downloadReceiptPdf(orderNumber, r, token).catch((e) => setError(String(e)))}
              className="mt-1 text-teal-deep underline"
            >
              {t('download')}
            </button>
          </li>
        ))}
      </ul>
      {sale && !cancelled && (
        <button
          type="button"
          onClick={handleStorno}
          disabled={busy}
          className="mt-4 rounded-[--radius-md] border border-red-300 px-4 py-2 text-sm font-semibold text-red-700 hover:bg-red-50 disabled:opacity-60"
        >
          {t('stornoButton')}
        </button>
      )}
      {error && <p role="alert" className="mt-2 text-sm text-red-700">{error}</p>}
    </section>
  );
}
