import { useMemo, type ComponentProps } from 'react';
import { useLocale } from 'next-intl';
import { createNavigation } from 'next-intl/navigation';
import { localizePath, routePath } from '@/lib/page-paths';
import { routing } from './routing';

// next-intl's navigation, with page paths translated per locale (lib/page-paths).
// Callers always use the English route ('/about'); Croatian visitors get '/hr/o-nama/'.
const navigation = createNavigation(routing);

type LinkProps = ComponentProps<typeof navigation.Link>;
type Router = ReturnType<typeof navigation.useRouter>;

export function Link({ href, locale, ...rest }: LinkProps) {
  const currentLocale = useLocale();
  const localized = typeof href === 'string' ? localizePath(locale || currentLocale, href) : href;
  return <navigation.Link href={localized} locale={locale} {...rest} />;
}

/** The current English route ('/about'), whatever the URL's language. Shop paths stay as in the URL. */
export function usePathname(): string {
  const locale = useLocale();
  return routePath(locale, navigation.usePathname());
}

export function useRouter(): Router {
  const locale = useLocale();
  const router = navigation.useRouter();

  return useMemo(() => {
    const localize = <T,>(href: T, target?: string): T =>
      typeof href === 'string' ? (localizePath(target ?? locale, href) as T) : href;
    return {
      ...router,
      push: (href, options) => router.push(localize(href, options?.locale), options),
      replace: (href, options) => router.replace(localize(href, options?.locale), options),
      prefetch: (href, options) => router.prefetch(localize(href, options?.locale), options),
    };
  }, [router, locale]);
}
