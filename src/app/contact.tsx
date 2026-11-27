import * as Clipboard from 'expo-clipboard';
import { GlassView } from 'expo-glass-effect';
import * as Haptics from 'expo-haptics';
import { router, useLocalSearchParams } from 'expo-router';
import { type SFSymbol, SymbolView } from 'expo-symbols';
import { Pressable, ScrollView, StyleSheet, Text, useWindowDimensions, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';

import { bridge } from '@/client/bridge';
import { formatPhone, ltr, toE164 } from '@/client/phone';
import { useClient } from '@/client/store';
import type { Contact } from '@/client/types';
import { useStrings } from '@/i18n';
import { monogram } from '@/ui/Avatar';

import { ClientNative } from '../../modules/phone-bridge';

/**
 * The contact card, drawn like the iOS 27 card for a contact without a photo: the poster
 * gradient, the large monogram, the name, the round action buttons and the grouped rows.
 *
 * It is a replica on purpose. The system card (`CNContactViewController`) always shows its
 * own call and message buttons, and those use the iPhone's cellular line and the Messages
 * app. Here they go through the Android phone. Saving a contact still uses the system's
 * "New Contact" editor.
 */
export default function ContactCard() {
  const t = useStrings();
  const insets = useSafeAreaInsets();
  const { width } = useWindowDimensions();
  const { id, number } = useLocalSearchParams<{ id?: string; number?: string }>();
  const stored = useClient((s) => (id ? s.contacts.find((c) => c.id === id) : undefined));
  // A card can also open for a bare number, for example from the call list.
  const contact: Contact | null =
    stored ?? (number ? { id: `number:${number}`, displayName: '', phones: [{ number, label: t.calls.mobile }] } : null);

  if (!contact) return <View style={styles.root} />;

  const title = contact.displayName || ltr(formatPhone(contact.phones[0]?.number ?? ''));
  const initials = contact.displayName ? monogram(contact.displayName) : null;
  const first = contact.phones[0]?.number;
  const onIphone = contact.origin === 'iphone' || contact.origin === 'both';
  const circle = Math.min(232, Math.round(width * 0.6));

  const call = (target: string) => {
    Haptics.impactAsync(Haptics.ImpactFeedbackStyle.Medium);
    router.back();
    bridge.dial(toE164(target));
  };
  const message = (target: string) => {
    router.back();
    router.push({ pathname: '/conversation/[threadId]', params: { threadId: `t-${toE164(target)}` } });
  };

  return (
    <View style={styles.root}>
      <ScrollView contentContainerStyle={{ paddingTop: 102, paddingBottom: insets.bottom + 24 }} showsVerticalScrollIndicator={false}>
        <View style={[styles.poster, { width: circle, height: circle, borderRadius: circle / 2 }]}>
          {initials ? (
            <Text allowFontScaling={false} style={[styles.initials, { fontSize: circle * 0.47 }]}>
              {initials}
            </Text>
          ) : (
            <SymbolView name="person.fill" size={circle * 0.5} tintColor="rgba(255,255,255,0.92)" />
          )}
        </View>
        <Text style={styles.name} numberOfLines={2}>
          {title}
        </Text>
        {!contact.displayName ? <Text style={styles.kind}>{t.contacts.unknown.toLocaleUpperCase()}</Text> : null}

        <View style={styles.actions}>
          <ActionButton symbol="message.fill" label={t.common.message} onPress={first ? () => message(first) : undefined} />
          <ActionButton symbol="phone.fill" label={t.common.call} onPress={first ? () => call(first) : undefined} />
          <ActionButton symbol="video.fill" label={t.contacts.video} />
          <ActionButton symbol="envelope.fill" label={t.contacts.mail} />
        </View>

        <View style={styles.card}>
          {contact.phones.map((phone, i) => (
            <View key={`${phone.number}-${i}`}>
              <Pressable
                onPress={() => call(phone.number)}
                onLongPress={async () => {
                  await Clipboard.setStringAsync(phone.number);
                  Haptics.notificationAsync(Haptics.NotificationFeedbackType.Success);
                }}
                style={({ pressed }) => [styles.phoneRow, pressed && styles.pressed]}>
                <Text style={styles.phoneLabel}>{phone.label}</Text>
                <Text style={styles.phoneNumber}>{ltr(formatPhone(phone.number))}</Text>
              </Pressable>
              {i < contact.phones.length - 1 ? <View style={styles.cardSeparator} /> : null}
            </View>
          ))}
        </View>

        <View style={styles.card}>
          {first ? (
            <Pressable onPress={() => message(first)} style={({ pressed }) => [styles.linkRow, pressed && styles.pressed]}>
              <Text style={styles.link}>{t.contacts.sendMessage}</Text>
            </Pressable>
          ) : null}
          {!onIphone && ClientNative?.createContact ? (
            <>
              <View style={styles.cardSeparator} />
              <Pressable
                onPress={() => void ClientNative?.createContact?.(contact.displayName, contact.phones)}
                style={({ pressed }) => [styles.linkRow, pressed && styles.pressed]}>
                <Text style={styles.link}>{t.contacts.createContact}</Text>
              </Pressable>
            </>
          ) : null}
        </View>
      </ScrollView>

      <Pressable
        onPress={() => router.back()}
        accessibilityRole="button"
        accessibilityLabel={t.common.cancel}
        style={[styles.close, { top: 16 }]}
        hitSlop={8}>
        <GlassView style={styles.closeGlass} isInteractive>
          <SymbolView name="xmark" size={17} weight="medium" tintColor="#000" />
        </GlassView>
      </Pressable>
    </View>
  );
}

function ActionButton({ symbol, label, onPress }: { symbol: SFSymbol; label: string; onPress?: () => void }) {
  const disabled = !onPress;
  return (
    <Pressable
      disabled={disabled}
      onPress={onPress}
      accessibilityRole="button"
      accessibilityLabel={label}
      accessibilityState={{ disabled }}>
      {({ pressed }) => (
        <View style={[styles.action, pressed && { opacity: 0.6 }]}>
          <SymbolView name={symbol} size={24} tintColor={disabled ? 'rgba(255,255,255,0.3)' : '#FFFFFF'} />
        </View>
      )}
    </Pressable>
  );
}

const styles = StyleSheet.create({
  // Colours measured on the iOS 27 card for a contact without a photo.
  root: {
    flex: 1,
    experimental_backgroundImage: 'linear-gradient(180deg, #9FAEC6 0%, #8E9ABA 42%, #6A77AE 72%, #4A5290 100%)',
  },
  poster: {
    alignSelf: 'center',
    alignItems: 'center',
    justifyContent: 'center',
    borderWidth: 1,
    borderColor: 'rgba(255,255,255,0.28)',
    backgroundColor: 'rgba(255,255,255,0.04)',
  },
  initials: { color: 'rgba(255,255,255,0.92)', fontWeight: '500' },
  name: { marginTop: 16, paddingHorizontal: 24, textAlign: 'center', fontSize: 24, fontWeight: '700', color: '#FFFFFF' },
  kind: { marginTop: 4, textAlign: 'center', fontSize: 12, fontWeight: '600', color: 'rgba(255,255,255,0.9)', letterSpacing: 0.3 },
  actions: { flexDirection: 'row', justifyContent: 'center', gap: 8, marginTop: 20, marginBottom: 20 },
  action: {
    width: 62,
    height: 62,
    borderRadius: 31,
    alignItems: 'center',
    justifyContent: 'center',
    backgroundColor: 'rgba(110,130,215,0.45)',
    borderWidth: StyleSheet.hairlineWidth,
    borderColor: 'rgba(30,40,110,0.5)',
  },
  card: { marginHorizontal: 16, marginBottom: 8, borderRadius: 26, backgroundColor: 'rgba(118,138,232,0.42)', overflow: 'hidden' },
  cardSeparator: { height: StyleSheet.hairlineWidth, marginHorizontal: 16, backgroundColor: 'rgba(255,255,255,0.3)' },
  phoneRow: { paddingHorizontal: 16, paddingVertical: 14, gap: 2 },
  phoneLabel: { fontSize: 15, color: '#FFFFFF', textAlign: 'left' },
  phoneNumber: { fontSize: 17, color: '#FFFFFF', textAlign: 'left' },
  linkRow: { paddingHorizontal: 16, minHeight: 53, justifyContent: 'center' },
  link: { fontSize: 17, color: '#FFFFFF', textAlign: 'left' },
  pressed: { backgroundColor: 'rgba(255,255,255,0.12)' },
  close: { position: 'absolute', start: 16 },
  closeGlass: { width: 44, height: 44, borderRadius: 22, alignItems: 'center', justifyContent: 'center' },
});
