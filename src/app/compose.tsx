import { GlassView } from 'expo-glass-effect';
import { router, Stack } from 'expo-router';
import { useMemo, useState } from 'react';
import { FlatList, I18nManager, StyleSheet, Text, TextInput, View } from 'react-native';

import { bridge } from '@/client/bridge';
import { formatPhone, ltr, toE164 } from '@/client/phone';
import { getState, useClient } from '@/client/store';
import { useStrings } from '@/i18n';
import { Avatar } from '@/ui/Avatar';
import { C } from '@/ui/colors';
import { Composer } from '@/ui/Composer';
import { useKeyboardHeight } from '@/ui/keyboard';
import { Row, Separator } from '@/ui/Row';

/**
 * "New Message" sheet, laid out like iOS 27 Messages: the title with a close button on the
 * trailing side, the "To:" capsule, the service caption, matching contacts while typing, and
 * the message field at the bottom. Sending opens the conversation.
 */
export default function NewMessage() {
  const t = useStrings();
  const contacts = useClient((s) => s.contacts);
  const [to, setTo] = useState('');
  /** The number behind a contact picked from the list; cleared when the field is edited. */
  const [picked, setPicked] = useState<string | null>(null);
  const keyboard = useKeyboardHeight();

  const matches = useMemo(() => {
    const q = to.trim().toLowerCase();
    if (!q || picked) return [];
    return contacts
      .flatMap((c) => c.phones.map((p) => ({ contact: c, phone: p })))
      .filter(({ contact, phone }) => contact.displayName.toLowerCase().includes(q) || phone.number.includes(q))
      .slice(0, 20);
  }, [contacts, to, picked]);

  const recipient = picked ?? (/\d{3,}/.test(to) ? to.trim() : null);

  const openThread = (address: string) => {
    router.back();
    router.push({ pathname: '/conversation/[threadId]', params: { threadId: `t-${toE164(address)}` } });
  };

  const send = (text: string) => {
    if (!recipient) return false;
    bridge.sendSms(toE164(recipient), text, getState().gateway?.sims[0]?.slot);
    openThread(recipient);
  };

  return (
    <View style={[styles.container, { paddingBottom: keyboard }]}>
      <Stack.Toolbar placement="right">
        <Stack.Toolbar.Button icon="xmark" accessibilityLabel={t.common.cancel} onPress={() => router.back()} />
      </Stack.Toolbar>
      <FlatList
        contentInsetAdjustmentBehavior="automatic"
        keyboardShouldPersistTaps="handled"
        keyboardDismissMode="none"
        data={matches}
        keyExtractor={(m) => `${m.contact.id}-${m.phone.number}`}
        ListHeaderComponent={
          <View>
            <GlassView style={styles.toField}>
              <Text style={styles.toLabel}>{t.messages.to}</Text>
              <TextInput
                autoFocus
                style={[styles.toInput, picked ? { color: C.green } : null]}
                value={to}
                onChangeText={(value) => {
                  setTo(value);
                  setPicked(null);
                }}
                autoCorrect={false}
                autoCapitalize="words"
                returnKeyType="next"
              />
            </GlassView>
            {matches.length === 0 ? <Text style={styles.caption}>{t.messages.inputPlaceholder}</Text> : null}
          </View>
        }
        renderItem={({ item, index }) => (
          <View>
            <Row
              onPress={() => {
                setTo(item.contact.displayName);
                setPicked(item.phone.number);
              }}
              style={styles.match}>
              <Avatar name={item.contact.displayName} size={40} />
              <View style={styles.matchText}>
                <Text style={styles.matchName} numberOfLines={1}>
                  {item.contact.displayName}
                </Text>
                <Text style={styles.matchNumber} numberOfLines={1}>
                  {item.phone.label} {ltr(formatPhone(item.phone.number))}
                </Text>
              </View>
            </Row>
            {index < matches.length - 1 ? <Separator inset={68} trailing={16} /> : null}
          </View>
        )}
      />
      <Composer onSend={send} />
    </View>
  );
}

const styles = StyleSheet.create({
  container: { flex: 1, backgroundColor: C.background },
  toField: {
    flexDirection: 'row',
    alignItems: 'center',
    marginHorizontal: 16,
    marginTop: 12,
    minHeight: 48,
    borderRadius: 24,
    paddingHorizontal: 14,
  },
  toLabel: { fontSize: 17, color: C.secondaryLabel, marginEnd: 6 },
  toInput: { flex: 1, fontSize: 17, color: C.label, paddingVertical: 12, textAlign: I18nManager.isRTL ? 'right' : 'left' },
  caption: { textAlign: 'center', fontSize: 13, color: C.secondaryLabel, marginTop: 24 },
  match: { paddingHorizontal: 16, minHeight: 60, gap: 12 },
  matchText: { flex: 1 },
  matchName: { fontSize: 17, fontWeight: '600', color: C.label, textAlign: 'left' },
  matchNumber: { fontSize: 15, color: C.secondaryLabel, textAlign: 'left' },
});
