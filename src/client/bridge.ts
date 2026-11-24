import * as Device from 'expo-device';

import { mockCallLog, mockContacts, mockGateway, mockMessages } from './mock';
import { toE164 } from './phone';
import { getState, setState } from './store';
import type { ClientBridge, Sms } from './types';

/** Demo bridge: drives the UI with local data when no gateway is paired. */
const demoBridge: ClientBridge = {
  sendSms(address, body, simSlot) {
    const e164 = toE164(address);
    const existing = getState().messages.find((m) => toE164(m.address) === e164);
    const message: Sms = {
      id: `local-${Date.now()}`,
      threadId: existing?.threadId ?? `t-${e164}`,
      address: e164,
      body,
      timestamp: Date.now(),
      direction: 'out',
      read: true,
      simSlot,
      status: 'sending',
    };
    setState((s) => ({ messages: [...s.messages, message] }));
    setTimeout(() => {
      setState((s) => ({
        messages: s.messages.map((m) => (m.id === message.id ? { ...m, status: 'sent' } : m)),
      }));
    }, 700);
  },
  markThreadRead(threadId) {
    setState((s) => ({
      messages: s.messages.map((m) => (m.threadId === threadId && !m.read ? { ...m, read: true } : m)),
    }));
  },
  deleteThread(threadId) {
    setState((s) => ({ messages: s.messages.filter((m) => m.threadId !== threadId) }));
  },
  dial() {},
  setHotspot(enabled) {
    setState((s) => (s.gateway ? { gateway: { ...s.gateway, hotspotEnabled: enabled } } : {}));
  },
  ringGateway() {},
  syncAll() {},
};

export function startDemo(lang: 'en' | 'fa') {
  setState({
    demo: true,
    connection: 'connected',
    gateway: mockGateway(),
    messages: mockMessages(lang),
    contacts: mockContacts(lang),
    callLog: mockCallLog(),
  });
}

export function stopDemo() {
  setState({ demo: false, connection: 'unpaired', gateway: null, messages: [], contacts: [], callLog: [] });
}

/** Development builds on the simulator start in demo mode, since the simulator has no Bluetooth. */
export const shouldAutoDemo = __DEV__ && !Device.isDevice;

export const bridge: ClientBridge = demoBridge;
