import { requireOptionalNativeModule, type EventSubscription } from 'expo-modules-core';

export type ContactsSource = 'android' | 'iphone' | 'both';

/** Where Phone Bridge takes its data from. `chosen` is false until the user answers. */
export interface DataChoice {
  chosen: boolean;
  contactsSource: ContactsSource;
  smsHistory: boolean;
  callHistory: boolean;
  saveToIphone: boolean;
}

/** The call shown on the in-app call screen (iOS draws its own only on the lock screen). */
export interface ActiveCall {
  number: string;
  name?: string;
  direction: 'incoming' | 'outgoing';
  state: 'ringing' | 'dialing' | 'connecting' | 'active';
  /** Milliseconds since 1970, once the call connected. */
  connectedAt?: number;
  muted: boolean;
  speaker: boolean;
}

export interface NativeSnapshot {
  connection: 'unpaired' | 'searching' | 'connecting' | 'connected' | 'disconnected';
  data?: DataChoice;
  call?: ActiveCall;
  paired?: boolean;
  gatewayName?: string;
  messages?: Record<string, unknown>[];
  contacts?: Record<string, unknown>[];
  callLog?: Record<string, unknown>[];
  gateway?: Record<string, unknown>;
}

interface ClientModule {
  role(): 'client';
  getSnapshot(): Promise<NativeSnapshot>;
  getLogs(): Promise<string[]>;
  pair(uri: string): Promise<void>;
  unpair(): void;
  setDevHost(host: string | null): void;
  sendSms(address: string, body: string, simSlot: number | null): void;
  markThreadRead(threadId: string): void;
  deleteThread(threadId: string): void;
  dial(number: string): void;
  endCall(): void;
  setMuted(muted: boolean): void;
  setSpeaker(on: boolean): void;
  playDtmf(digits: string): void;
  setHotspot(on: boolean): void;
  ringGateway(start: boolean): void;
  syncAll(): void;
  requestPermissions(): Promise<{ notifications: boolean; contacts: boolean }>;
  setPref(key: string, value: boolean): void;
  getPrefs?(): { leftBehindAlert: boolean; lowBatteryAlert: boolean; messageSound: boolean; audioTestTone: boolean };
  removeSyncedContacts(): Promise<number>;
  setDataSources(source: ContactsSource, smsHistory: boolean, callHistory: boolean): void;
  setSaveToIphone(on: boolean): void;
  previewSaveToIphone(): Promise<number>;
  /** Opens the system "New Contact" editor; resolves true when the contact was saved. */
  createContact?(name: string, phones: { number: string; label: string }[]): Promise<boolean>;
  addListener(event: 'onState', cb: (s: NativeSnapshot) => void): EventSubscription;
  addListener(event: 'onChanged', cb: (e: { kinds: string[] }) => void): EventSubscription;
  addListener(event: 'onLog', cb: (e: { line: string }) => void): EventSubscription;
}

export interface GatewayState {
  running: boolean;
  bluetoothOn: boolean;
  connected: boolean;
  linkKind?: string;
  paired: boolean;
  pairing?: boolean;
  counts?: { sms: number; contacts: number; calls: number };
}

interface GatewayModule {
  role(): 'gateway';
  getState(): Promise<GatewayState>;
  getLogs(): Promise<string[]>;
  start(): Promise<void>;
  stop(): void;
  beginPairing(): Promise<{ uri: string; qrPng: string }>;
  endPairing(): void;
  unpair(): void;
  missingPermissions(): Promise<string[]>;
  requestPermissions(): Promise<string[]>;
  openBatterySettings(): void;
  isIgnoringBatteryOptimizations(): boolean;
  addListener(event: 'onState', cb: (s: GatewayState) => void): EventSubscription;
  addListener(event: 'onLog', cb: (e: { line: string }) => void): EventSubscription;
}

type Native = (ClientModule | GatewayModule) & { role(): 'client' | 'gateway' };

/** Native side of Phone Bridge. `null` when the dev build predates the module. */
export const PhoneBridge = requireOptionalNativeModule<Native>('PhoneBridge');

export const ClientNative = PhoneBridge?.role() === 'client' ? (PhoneBridge as ClientModule) : null;
export const GatewayNative = PhoneBridge?.role() === 'gateway' ? (PhoneBridge as GatewayModule) : null;
