import createNextIntlPlugin from 'next-intl/plugin';
import { pageRedirects, pageRewrites } from './src/lib/page-paths';
import { shopRedirects, shopRewrites } from './src/lib/shop-paths';

const withNextIntl = createNextIntlPlugin('./src/i18n/request.ts');

const nextConfig = {
  trailingSlash: true,
  images: {
    remotePatterns: [],
  },
  // Croatian URLs (/hr/paketi/..., /hr/o-nama): see src/lib/shop-paths.ts and src/lib/page-paths.ts.
  async redirects() {
    return [...shopRedirects(), ...pageRedirects()];
  },
  async rewrites() {
    return [...shopRewrites(), ...pageRewrites()];
  },
};

export default withNextIntl(nextConfig);
