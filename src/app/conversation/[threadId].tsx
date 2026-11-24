import * as Clipboard from 'expo-clipboard';
import { GlassView } from 'expo-glass-effect';
import * as Haptics from 'expo-haptics';
import { useLocalSearchParams } from 'expo-router';
import { SymbolView } from 'expo-symbols';
import { useEffect, useMemo, useRef, useState } from 'react';
import {
  FlatList,
  KeyboardAvoidingView,
  Pressable,
  StyleSheet,
  Text,
  TextInput,
  useColorScheme,
  View,
} from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';

import { bridge } from '@/client/bridge';
import { extractOtp, formatPhone, ltr } from '@/client/phone';
import { getState, selectThread, useClient } from '@/client/store';
import type { Sms } from '@/client/types';
import { useContactLookup } from '@/client/useContactName';
import { useLanguage, useStrings } from '@/i18n';
import { formatThreadStamp } from '@/i18n/format';
import { Avatar } from '@/ui/Avatar';
import { C } from '@/ui/colors';

const GROUP_GAP_MS = 60 * 60_000;
const HEADER_HEIGHT = 112;

type Item =
  | { kind: 'stamp'; key: string; timestamp: number }
  | { kind: 'sms'; key: string; sms: Sms; groupEnd: boolean; showStatus: boolean };

export default function ThreadScreen() {
  const { threadId } = useLocalSearchParams<{ threadId: string }>();
  const messages = useClient(selectThread(threadId));
  const lookup = useContactLookup();
  const insets = useSafeAreaInsets();
  const scheme = useColorScheme();
  const address = messages[0]?.address ?? threadId.replace(/^t-/, '');
  const name = lookup(address);

  useEffect(() => {
    bridge.markThreadRead(threadId);
  }, [threadId, messages.length]);

  const items = useMemo(() => buildItems(messages), [messages]);
  // A regular (not inverted) list: iOS 26 applies the keyboard's scroll edge effect to the
  // wrong end of an inverted list and washes out the messages.
  const list = useRef<FlatList<Item>>(null);
  const fade = scheme === 'dark' ? '0,0,0' : '255,255,255';

  return (
    <View style={styles.flex}>
      <KeyboardAvoidingView behavior="padding" style={styles.flex}>
        <FlatList
          ref={list}
          data={items}
          keyExtractor={(i) => i.key}
          keyboardDismissMode="interactive"
          contentContainerStyle={{ paddingTop: insets.top + HEADER_HEIGHT, paddingBottom: 8, flexGrow: 1, justifyContent: 'flex-end' }}
          onContentSizeChange={() => list.current?.scrollToEnd({ animated: false })}
          onLayout={() => list.current?.scrollToEnd({ animated: false })}
          renderItem={({ item }) => <ThreadItem item={item} />}
        />
        <Composer address={address} />
      </KeyboardAvoidingView>
      <View
        pointerEvents="box-none"
        style={[
          styles.header,
          {
            paddingTop: insets.top + 4,
            experimental_backgroundImage: `linear-gradient(180deg, rgba(${fade},0.96) 55%, rgba(${fade},0) 100%)`,
          },
        ]}>
        <Avatar name={name} size={58} />
        <GlassView style={styles.namePill} isInteractive>
          <Text style={styles.nameText} numberOfLines={1}>
            {name ?? ltr(formatPhone(address))}
          </Text>
          <SymbolView name="chevron.forward" size={10} weight="bold" tintColor={C.tertiaryLabel} />
        </GlassView>
      </View>
    </View>
  );
}

function buildItems(messages: Sms[]): Item[] {
  const out: Item[] = [];
  const lastOutId = [...messages].reverse().find((m) => m.direction === 'out')?.id;
  messages.forEach((m, i) => {
    const prev = messages[i - 1];
    const next = messages[i + 1];
    if (!prev || m.timestamp - prev.timestamp > GROUP_GAP_MS) {
      out.push({ kind: 'stamp', key: `s-${m.id}`, timestamp: m.timestamp });
    }
    const groupEnd = !next || next.direction !== m.direction || next.timestamp - m.timestamp > GROUP_GAP_MS;
    out.push({ kind: 'sms', key: m.id, sms: m, groupEnd, showStatus: m.id === lastOutId });
  });
  return out;
}

function ThreadItem({ item }: { item: Item }) {
  const t = useStrings();
  const lang = useLanguage();
  if (item.kind === 'stamp') {
    return (
      <Text style={styles.stamp}>
        {formatThreadStamp(item.timestamp, lang, t.common.today, t.common.yesterday)}
      </Text>
    );
  }
  return <Bubble sms={item.sms} groupEnd={item.groupEnd} showStatus={item.showStatus} />;
}

function Bubble({ sms, groupEnd, showStatus }: { sms: Sms; groupEnd: boolean; showStatus: boolean }) {
  const t = useStrings();
  const out = sms.direction === 'out';
  const otp = out ? null : extractOtp(sms.body);
  const [copied, setCopied] = useState(false);
  const status =
    sms.status === 'sending' ? t.messages.sending : sms.status === 'failed' ? t.messages.failed : t.messages.delivered;
  return (
    <View style={[styles.bubbleRow, out ? styles.alignEnd : styles.alignStart, { marginBottom: groupEnd ? 8 : 2 }]}>
      <View
        style={[
          styles.bubble,
          out ? styles.outgoing : styles.incoming,
          groupEnd && (out ? styles.tailEnd : styles.tailStart),
        ]}>
        <Text style={[styles.bubbleText, { color: out ? '#FFFFFF' : C.label }]}>{sms.body}</Text>
      </View>
      {otp ? (
        <Pressable
          onPress={async () => {
            await Clipboard.setStringAsync(otp);
            Haptics.notificationAsync(Haptics.NotificationFeedbackType.Success);
            setCopied(true);
          }}
          style={({ pressed }) => [styles.otpChip, pressed && { opacity: 0.6 }]}>
          <SymbolView name={copied ? 'checkmark' : 'doc.on.doc'} size={13} tintColor={C.blue} />
          <Text style={styles.otpText}>
            {copied ? t.messages.codeCopied : `${t.messages.copyCode} ${ltr(otp)}`}
          </Text>
        </Pressable>
      ) : null}
      {showStatus ? (
        <Text style={[styles.status, sms.status === 'failed' && { color: C.red }]}>{status}</Text>
      ) : null}
    </View>
  );
}

function Composer({ address }: { address: string }) {
  const t = useStrings();
  const insets = useSafeAreaInsets();
  const [text, setText] = useState('');
  const canSend = text.trim().length > 0;
  const send = () => {
    if (!canSend) return;
    const simSlot = getState().gateway?.sims[0]?.slot;
    bridge.sendSms(address, text.trim(), simSlot);
    setText('');
  };
  return (
    <View style={[styles.composer, { paddingBottom: Math.max(insets.bottom, 8) }]}>
      <GlassView style={styles.plus} isInteractive>
        <SymbolView name="plus" size={18} weight="medium" tintColor={C.label} />
      </GlassView>
      <GlassView style={styles.field}>
        <TextInput
          style={styles.input}
          value={text}
          onChangeText={setText}
          placeholder={t.messages.inputPlaceholder}
          placeholderTextColor={C.tertiaryLabel}
          multiline
        />
        {canSend ? (
          <Pressable onPress={send} accessibilityLabel={t.messages.send} hitSlop={8}>
            <SymbolView name="arrow.up.circle.fill" size={30} tintColor={C.green} />
          </Pressable>
        ) : (
          <SymbolView name="mic" size={18} tintColor={C.tertiaryLabel} style={{ marginEnd: 8, marginBottom: 7 }} />
        )}
      </GlassView>
    </View>
  );
}

const styles = StyleSheet.create({
  flex: { flex: 1 },
  header: {
    position: 'absolute',
    top: 0,
    left: 0,
    right: 0,
    alignItems: 'center',
    paddingBottom: 12,
  },
  namePill: {
    marginTop: -6,
    flexDirection: 'row',
    alignItems: 'center',
    gap: 4,
    paddingHorizontal: 12,
    paddingVertical: 6,
    borderRadius: 16,
    maxWidth: 260,
  },
  nameText: { fontSize: 15, fontWeight: '600', color: C.label },
  stamp: { textAlign: 'center', fontSize: 12, color: C.secondaryLabel, marginVertical: 10, fontWeight: '500' },
  bubbleRow: { paddingHorizontal: 16 },
  alignEnd: { alignItems: 'flex-end' },
  alignStart: { alignItems: 'flex-start' },
  bubble: { maxWidth: '78%', borderRadius: 18, paddingHorizontal: 12, paddingVertical: 7 },
  outgoing: { backgroundColor: C.green },
  incoming: { backgroundColor: C.fill },
  tailEnd: { borderBottomEndRadius: 6 },
  tailStart: { borderBottomStartRadius: 6 },
  bubbleText: { fontSize: 17, lineHeight: 22, textAlign: 'left' },
  otpChip: {
    flexDirection: 'row',
    alignItems: 'center',
    gap: 5,
    marginTop: 6,
    paddingHorizontal: 10,
    paddingVertical: 5,
    borderRadius: 14,
    backgroundColor: C.secondaryBackground,
  },
  otpText: { fontSize: 13, fontWeight: '600', color: C.blue },
  status: { fontSize: 11, color: C.secondaryLabel, marginTop: 3, fontWeight: '500' },
  composer: { flexDirection: 'row', alignItems: 'flex-end', gap: 8, paddingHorizontal: 14, paddingTop: 6 },
  plus: { width: 38, height: 38, borderRadius: 19, alignItems: 'center', justifyContent: 'center' },
  field: {
    flex: 1,
    flexDirection: 'row',
    alignItems: 'flex-end',
    minHeight: 38,
    borderRadius: 19,
    paddingStart: 14,
    paddingEnd: 4,
  },
  input: { flex: 1, fontSize: 17, color: C.label, paddingTop: 9, paddingBottom: 9, maxHeight: 140, textAlign: 'left' },
});
