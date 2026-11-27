import { useSyncExternalStore } from 'react';

import { toE164 } from './phone';
import type {
  CallLogEntry,
  ConnectionState,
  Contact,
  Conversation,
  GatewayStatus,
  Sms,
} from './types';
import type { ActiveCall, DataChoice } from '../../modules/phone-bridge';

export interface ClientState {
  connection: ConnectionState;
  gateway: GatewayStatus | null;
  messages: Sms[];
  contacts: Contact[];
  callLog: CallLogEntry[];
  /** True while the app runs on demo data instead of a paired gateway. */
  demo: boolean;
  prefs: Prefs;
  /** Where Phone Bridge takes its data from; null in demo mode or before the native snapshot. */
  data: DataChoice | null;
  /** The call in progress, for the in-app call screen. */
  activeCall: ActiveCall | null;
  /** The most recent call, kept after it ends so the call screen can say "Call Ended". */
  lastCall: ActiveCall | null;
}

export interface Prefs {
  /** Alert when the link drops while the gateway was nearby (phone left behind). */
  leftBehindAlert: boolean;
  /** Alert when the gateway battery falls to 20%. */
  lowBatteryAlert: boolean;
  /** Play a sound for SMS notifications. */
  messageSound: boolean;
  /** Play a test tone in calls while no call audio arrives (Phase 2 testing). */
  audioTestTone: boolean;
}

let state: ClientState = {
  connection: 'unpaired',
  gateway: null,
  messages: [],
  contacts: [],
  callLog: [],
  demo: false,
  prefs: { leftBehindAlert: true, lowBatteryAlert: true, messageSound: true, audioTestTone: true },
  data: null,
  activeCall: null,
  lastCall: null,
};

const listeners = new Set<() => void>();

export function getState(): ClientState {
  return state;
}

export function setState(patch: Partial<ClientState> | ((s: ClientState) => Partial<ClientState>)) {
  const next = typeof patch === 'function' ? patch(state) : patch;
  state = { ...state, ...next };
  derivedCache.clear();
  listeners.forEach((l) => l());
}

function subscribe(listener: () => void) {
  listeners.add(listener);
  return () => listeners.delete(listener);
}

export function useClient<T>(selector: (s: ClientState) => T): T {
  return useSyncExternalStore(subscribe, () => selector(state));
}

/** Memoizes derived values until the next state change, so selectors return stable references. */
const derivedCache = new Map<string, unknown>();
function derived<T>(key: string, compute: () => T): T {
  if (!derivedCache.has(key)) derivedCache.set(key, compute());
  return derivedCache.get(key) as T;
}

export function selectConversations(s: ClientState): Conversation[] {
  return derived('conversations', () => {
    const byThread = new Map<string, Conversation>();
    for (const m of s.messages) {
      const c = byThread.get(m.threadId);
      if (!c) {
        byThread.set(m.threadId, {
          threadId: m.threadId,
          address: m.address,
          lastMessage: m,
          unreadCount: m.direction === 'in' && !m.read ? 1 : 0,
        });
      } else {
        if (m.timestamp > c.lastMessage.timestamp) c.lastMessage = m;
        if (m.direction === 'in' && !m.read) c.unreadCount += 1;
      }
    }
    return [...byThread.values()].sort((a, b) => b.lastMessage.timestamp - a.lastMessage.timestamp);
  });
}

export function selectThread(threadId: string) {
  return (s: ClientState): Sms[] =>
    derived(`thread:${threadId}`, () =>
      s.messages.filter((m) => m.threadId === threadId).sort((a, b) => a.timestamp - b.timestamp),
    );
}

export function selectContactIndex(s: ClientState): Map<string, Contact> {
  return derived('contactIndex', () => {
    const index = new Map<string, Contact>();
    for (const c of s.contacts) for (const p of c.phones) index.set(toE164(p.number), c);
    return index;
  });
}

export function selectUnreadTotal(s: ClientState): number {
  return selectConversations(s).reduce((sum, c) => sum + c.unreadCount, 0);
}

export function selectMissedCount(s: ClientState): number {
  return s.callLog.filter((c) => c.kind === 'missed').length;
}
