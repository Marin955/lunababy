'use client';

import React, { useEffect, useState } from 'react';
import { useLocale, useTranslations } from 'next-intl';
import { BOXNOW_PARTNER_ID } from './providers';
import type { PickupPoint } from './providers';

// BOX NOW's map widget (https://boxnow.hr/diy/widget/developers). Their client
// script (widget-cdn.boxnow.hr/map-widget/client/v5.js) only builds this iframe
// and listens for the locker the customer picks; it binds a new click handler
// every time it runs, which doubled the map under React. So we render the same
// iframe ourselves, with the same URL parameters, and handle the same message.
// A partner id is optional: without one the script sends partnerId=0.
// autoclose must stay "no": with "yes" the map shows its own "Izbor" buttons and
// never posts the chosen locker to the page. We close the map ourselves.
const WIDGET_ORIGIN = 'https://widget-v5.boxnow.hr';

interface BoxNowLocker {
  boxnowLockerId?: string | number;
  boxnowLockerName?: string;
  boxnowLockerAddressLine1?: string;
  boxnowLockerPostalCode?: string;
  /** The city (BOX NOW sends it as the second address line). */
  boxnowLockerAddressLine2?: string;
  boxnowClose?: string;
}

interface BoxNowWidgetProps {
  onSelect: (point: PickupPoint) => void;
  /** Postal code from the address form, to centre the map. */
  zip?: string;
  buttonId?: string;
}

function widgetUrl(zip: string | undefined, language: string): string {
  const params = new URLSearchParams({
    partnerId: BOXNOW_PARTNER_ID || '0',
    // With a postal code the map starts there; otherwise it asks for the location.
    gps: zip ? 'no' : 'yes',
    autoselect: 'yes',
    autoclose: 'no',
    language,
  });
  if (zip) params.set('zip', zip);
  return `${WIDGET_ORIGIN}/iframe.html?${params.toString()}`;
}

export default function BoxNowWidget({ onSelect, zip, buttonId }: BoxNowWidgetProps) {
  const t = useTranslations('checkout.pickup');
  const locale = useLocale();
  const [open, setOpen] = useState(false);

  useEffect(() => {
    if (!open) return;

    const onMessage = (event: MessageEvent) => {
      if (event.origin !== WIDGET_ORIGIN) return;
      const data = event.data as BoxNowLocker | string | null;
      if (!data) return;
      if (data === 'closeIframe' || (typeof data === 'object' && data.boxnowClose === 'yes')) {
        setOpen(false);
        return;
      }
      if (typeof data !== 'object' || data.boxnowLockerId == null || data.boxnowLockerId === '') return;

      const id = String(data.boxnowLockerId);
      const address = [
        data.boxnowLockerAddressLine1,
        [data.boxnowLockerPostalCode, data.boxnowLockerAddressLine2].filter(Boolean).join(' '),
      ]
        .filter(Boolean)
        .join(', ');
      setOpen(false);
      onSelect({
        provider: 'boxnow',
        id,
        name: data.boxnowLockerName || `BOX NOW ${id}`,
        address: address || null,
      });
    };

    window.addEventListener('message', onMessage);
    return () => window.removeEventListener('message', onMessage);
  }, [open, onSelect]);

  return (
    <div>
      <button
        id={buttonId}
        type="button"
        aria-expanded={open}
        onClick={() => setOpen((value) => !value)}
        className="inline-flex min-h-11 items-center justify-center rounded-[--radius-md] border-2 border-teal-deep px-5 py-2.5 text-sm font-semibold text-text-dark hover:bg-teal-pale cursor-pointer"
      >
        {t('openMap')}
      </button>
      {open && (
        <div className="mt-3 h-[70vh] max-h-[620px] min-h-[420px] overflow-hidden rounded-[--radius-md] border border-teal-light">
          <iframe
            src={widgetUrl(zip?.trim() || undefined, locale === 'en' ? 'en' : 'hr')}
            title={t('openMap')}
            allow="geolocation"
            className="h-full w-full border-0"
          />
        </div>
      )}
    </div>
  );
}
