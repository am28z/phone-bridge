/** Client-side models. They mirror the wire protocol in packages/protocol/PROTOCOL.md. */

export type ConnectionState =
  | 'unpaired'
  | 'searching'
  | 'connecting'
  | 'connected'
  | 'disconnected';

export interface SimInfo {
  slot: number;
  carrierName: string;
  /** 0-4, like the status bar. */
  signalLevel: number;
  networkType: string;
}

export interface GatewayStatus {
  deviceName: string;
  batteryPercent: number;
  charging: boolean;
  sims: SimInfo[];
  hotspotEnabled: boolean;
}

export type SmsStatus = 'sending' | 'sent' | 'failed';

export interface Sms {
  id: string;
  threadId: string;
  /** E.164 when the sender is a phone number, otherwise an alphanumeric sender ID. */
  address: string;
  body: string;
  timestamp: number;
  direction: 'in' | 'out';
  read: boolean;
  simSlot?: number;
  status?: SmsStatus;
}

export interface ContactPhone {
  number: string;
  label: string;
}

export interface Contact {
  id: string;
  displayName: string;
  phones: ContactPhone[];
  /** Which phone the contact comes from; "both" when the same person is on each. */
  origin?: 'iphone' | 'android' | 'both';
}

export type CallKind = 'incoming' | 'outgoing' | 'missed' | 'rejected' | 'blocked';

export interface CallLogEntry {
  id: string;
  number: string;
  timestamp: number;
  durationSec: number;
  kind: CallKind;
  simSlot?: number;
}

export interface Conversation {
  threadId: string;
  address: string;
  lastMessage: Sms;
  unreadCount: number;
}

/** Commands the client sends to the gateway. JS never touches the transport itself. */
export interface ClientBridge {
  sendSms(address: string, body: string, simSlot?: number): void;
  markThreadRead(threadId: string): void;
  deleteThread(threadId: string): void;
  dial(number: string, simSlot?: number): void;
  setHotspot(enabled: boolean): void;
  ringGateway(start: boolean): void;
  syncAll(): void;
}
