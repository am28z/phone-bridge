import * as Device from 'expo-device';

import { ClientNative, type ContactsSource, type NativeSnapshot } from '../../modules/phone-bridge';
import { mockCallLog, mockContacts, mockGateway, mockMessages } from './mock';
import { toE164 } from './phone';
import { getState, setState } from './store';
import type { CallLogEntry, ClientBridge, Contact, GatewayStatus, Sms } from './types';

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
  dial(number) {
    // Shows the real CallKit outgoing call screen even in demo mode when the module exists.
    ClientNative?.dial(number);
  },
  setHotspot(enabled) {
    setState((s) => (s.gateway ? { gateway: { ...s.gateway, hotspotEnabled: enabled } } : {}));
  },
  ringGateway() {},
  syncAll() {},
};

/** Native bridge: commands go to the Swift module, data comes back as snapshots. */
const nativeBridge: ClientBridge = {
  sendSms: (address, body, simSlot) => ClientNative?.sendSms(toE164(address), body, simSlot ?? null),
  markThreadRead: (threadId) => ClientNative?.markThreadRead(threadId),
  deleteThread: (threadId) => ClientNative?.deleteThread(threadId),
  dial: (number) => ClientNative?.dial(toE164(number)),
  setHotspot: (on) => ClientNative?.setHotspot(on),
  ringGateway: (start) => ClientNative?.ringGateway(start),
  syncAll: () => ClientNative?.syncAll(),
};

/** Routes every call to the demo or the native bridge, depending on the current mode. */
export const bridge: ClientBridge = {
  sendSms: (...a) => active().sendSms(...a),
  markThreadRead: (...a) => active().markThreadRead(...a),
  deleteThread: (...a) => active().deleteThread(...a),
  dial: (...a) => active().dial(...a),
  setHotspot: (...a) => active().setHotspot(...a),
  ringGateway: (...a) => active().ringGateway(...a),
  syncAll: () => active().syncAll(),
};

function active(): ClientBridge {
  return getState().demo || !ClientNative ? demoBridge : nativeBridge;
}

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
  void refreshFromNative();
}

/** Development builds on the simulator start in demo mode, since the simulator has no Bluetooth. */
export const shouldAutoDemo = __DEV__ && !Device.isDevice;

let subscribed = false;

/**
 * Subscribes to the native module once and mirrors its data into the store. On the simulator,
 * falls back to demo data only when no gateway is paired.
 */
export async function initClient(lang: 'en' | 'fa') {
  if (subscribed) return;
  subscribed = true;
  if (!ClientNative) {
    if (shouldAutoDemo) startDemo(lang);
    return;
  }
  const prefs = ClientNative.getPrefs?.();
  if (prefs) setState({ prefs });
  ClientNative.addListener('onState', () => void refreshFromNative());
  ClientNative.addListener('onChanged', () => void refreshFromNative());
  const snap = await ClientNative.getSnapshot();
  if (snap.connection === 'unpaired' && shouldAutoDemo) startDemo(lang);
  else setState((s) => ({ ...fromSnapshot(snap), lastCall: snap.call ?? s.lastCall }));
}

async function refreshFromNative() {
  if (!ClientNative || getState().demo) return;
  const snap = await ClientNative.getSnapshot();
  if (getState().demo) return;
  setState((s) => ({ ...fromSnapshot(snap), lastCall: snap.call ?? s.lastCall }));
}

function fromSnapshot(snap: NativeSnapshot) {
  return {
    connection: snap.connection,
    gateway: (snap.gateway as unknown as GatewayStatus | undefined) ?? null,
    messages: (snap.messages ?? []) as unknown as Sms[],
    contacts: (snap.contacts ?? []) as unknown as Contact[],
    callLog: (snap.callLog ?? []) as unknown as CallLogEntry[],
    data: snap.data ?? null,
    activeCall: snap.call ?? null,
  };
}

/** Saves where Phone Bridge takes its data from; the native side drops and fetches to match. */
export function setDataSources(source: ContactsSource, smsHistory: boolean, callHistory: boolean) {
  setState((s) => (s.data ? { data: { ...s.data, chosen: true, contactsSource: source, smsHistory, callHistory } } : {}));
  ClientNative?.setDataSources(source, smsHistory, callHistory);
}

export function setSaveToIphone(on: boolean) {
  setState((s) => (s.data ? { data: { ...s.data, saveToIphone: on } } : {}));
  ClientNative?.setSaveToIphone(on);
}
