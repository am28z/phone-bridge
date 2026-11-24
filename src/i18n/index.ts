import { useLocales } from 'expo-localization';

import { en, fa, type Strings } from './strings';

export type Language = 'en' | 'fa';

/** Returns the app language. iOS and Android resolve it from the per-app language setting. */
export function useLanguage(): Language {
  const locales = useLocales();
  return locales[0]?.languageCode === 'fa' ? 'fa' : 'en';
}

export function useStrings(): Strings {
  return useLanguage() === 'fa' ? fa : en;
}
