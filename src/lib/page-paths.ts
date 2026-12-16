// Croatian URLs for every public page outside the shop (shop URLs: lib/shop-paths).
//
//   hr: /hr/o-nama/    /hr/kosarica/
//   en: /en/about/     /en/cart/
//
// App routes keep their English folder names, and code keeps linking to the English
// path ('/about'): Link and useRouter in i18n/navigation, and localePath in
// lib/site-metadata, translate it. next.config.ts rewrites the Croatian URLs onto the
// routes and redirects the old ones (/hr/about) here. The admin panel stays untranslated.
// Imported by next.config.ts, so it must not use the '@/...' alias.

/** English route -> Croatian URL, without locale prefix. */
const HR_PAGES: Readonly<Record<string, string>> = {
  '/about': '/o-nama',
  '/contact': '/kontakt',
  '/faq': '/cesta-pitanja',
  '/shipping-info': '/dostava',
  '/returns': '/povrati',
  '/privacy': '/privatnost',
  '/terms': '/uvjeti-poslovanja',
  '/cart': '/kosarica',
  '/checkout': '/blagajna',
  '/order-confirmation': '/potvrda-narudzbe',
  '/signin': '/prijava',
  '/register': '/registracija',
  '/profile': '/profil',
  '/profile/addresses': '/profil/adrese',
  '/profile/orders': '/profil/narudzbe',
};

/** Same, for routes followed by one dynamic segment (/review/<token>). */
const HR_DYNAMIC_PAGES: Readonly<Record<string, string>> = {
  '/review': '/recenzija',
};

const invert = (map: Readonly<Record<string, string>>) =>
  Object.fromEntries(Object.entries(map).map(([en, hr]) => [hr, en]));

const EN_PAGES = invert(HR_PAGES);
const EN_DYNAMIC_PAGES = invert(HR_DYNAMIC_PAGES);

function translate(
  path: string,
  pages: Readonly<Record<string, string>>,
  dynamicPages: Readonly<Record<string, string>>,
): string {
  const [, pathname, suffix] = path.match(/^([^?#]*)(.*)$/)!;
  const trimmed = pathname.replace(/\/$/, '');
  if (pages[trimmed]) return pages[trimmed] + suffix;

  const dynamic = trimmed.match(/^(\/[^/]+)(\/[^/]+)?$/);
  if (dynamic && dynamicPages[dynamic[1]]) return dynamicPages[dynamic[1]] + (dynamic[2] ?? '') + suffix;

  return path;
}

/** The path to show for an English route: '/terms#withdrawal' -> '/uvjeti-poslovanja#withdrawal' (hr). */
export function localizePath(locale: string, path: string): string {
  return locale === 'hr' ? translate(path, HR_PAGES, HR_DYNAMIC_PAGES) : path;
}

/** The reverse: the English route behind a URL path. */
export function routePath(locale: string, path: string): string {
  return locale === 'hr' ? translate(path, EN_PAGES, EN_DYNAMIC_PAGES) : path;
}

interface RouteRule {
  source: string;
  destination: string;
}

const hrRules: { route: string; url: string }[] = [
  ...Object.entries(HR_PAGES).map(([route, url]) => ({ route: `/hr${route}`, url: `/hr${url}` })),
  ...Object.entries(HR_DYNAMIC_PAGES).map(([route, url]) => ({ route: `/hr${route}/:id`, url: `/hr${url}/:id` })),
];

/** Rewrites that serve the Croatian URLs from the English routes. */
export function pageRewrites(): RouteRule[] {
  return hrRules.map(({ route, url }) => ({ source: url, destination: route }));
}

/** Permanent redirects from the English URLs the Croatian site used before. The query string is kept. */
export function pageRedirects(): (RouteRule & { permanent: true })[] {
  // Trailing slash (next.config `trailingSlash: true`) so each old URL takes one hop.
  return hrRules.map(({ route, url }) => ({ source: route, destination: `${url}/`, permanent: true as const }));
}
