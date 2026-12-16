import React from 'react';

// Payment methods offered through Stripe Checkout. The files in /public/images/payments are the brands' own
// artwork (only cropped to the mark), so don't redraw or recolour them:
//   Apple Pay, Google Pay   acceptance marks from developer.apple.com and developers.google.com
//   American Express        logo from aexp-static.com
//   Revolut Pay             wordmark from assets.revolut.com
//   Visa, Mastercard, Maestro   current brand marks, via Wikimedia Commons
// `framed` logos get a card-shaped background; the others already include their own.
const MARKS: { name: string; file: string; framed?: boolean }[] = [
  { name: 'Visa', file: 'visa.svg', framed: true },
  { name: 'Mastercard', file: 'mastercard.svg', framed: true },
  { name: 'Maestro', file: 'maestro.svg', framed: true },
  { name: 'American Express', file: 'american-express.svg' },
  { name: 'Apple Pay', file: 'apple-pay.svg' },
  { name: 'Google Pay', file: 'google-pay.svg' },
  { name: 'Revolut Pay', file: 'revolut.svg', framed: true },
];

export default function PaymentIcons({ label }: { label: string }) {
  return (
    <ul aria-label={label} className="flex items-center gap-2 flex-wrap justify-center">
      {MARKS.map(({ name, file, framed }) => (
        <li
          key={name}
          className={`flex h-7 items-center justify-center ${framed ? 'w-11 rounded-[5px] border border-gray-300 bg-white px-1.5 py-1' : ''}`}
        >
          {/* eslint-disable-next-line @next/next/no-img-element -- small static SVG, nothing to optimise */}
          <img
            src={`/images/payments/${file}`}
            alt={name}
            title={name}
            loading="lazy"
            className={framed ? 'max-h-full max-w-full' : 'h-7 w-auto'}
          />
        </li>
      ))}
    </ul>
  );
}
