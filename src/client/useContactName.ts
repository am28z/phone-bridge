import { toE164 } from './phone';
import { selectContactIndex, useClient } from './store';

/** Resolves a phone number or sender ID to a contact name, or null when unknown. */
export function useContactLookup() {
  const index = useClient(selectContactIndex);
  return (address: string): string | null => index.get(toE164(address))?.displayName ?? null;
}
