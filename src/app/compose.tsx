import { router, Stack } from 'expo-router';
import { useMemo, useState } from 'react';
import { FlatList, StyleSheet, Text, TextInput, View } from 'react-native';

import { formatPhone, ltr, toE164 } from '@/client/phone';
import { useClient } from '@/client/store';
import { useStrings } from '@/i18n';
import { Avatar } from '@/ui/Avatar';
import { C } from '@/ui/colors';
import { Row, Separator } from '@/ui/Row';

/** "New Message" sheet: pick a recipient, then continue in the thread screen. */
export default function NewMessage() {
  const t = useStrings();
  const contacts = useClient((s) => s.contacts);
  const [to, setTo] = useState('');

  const matches = useMemo(() => {
    const q = to.trim().toLowerCase();
    if (!q) return [];
    return contacts
      .flatMap((c) => c.phones.map((p) => ({ contact: c, phone: p })))
      .filter(({ contact, phone }) => contact.displayName.toLowerCase().includes(q) || phone.number.includes(q))
      .slice(0, 20);
  }, [contacts, to]);

  const open = (address: string) => {
    const e164 = toE164(address);
    router.back();
    router.push({ pathname: '/conversation/[threadId]', params: { threadId: `t-${e164}` } });
  };

  return (
    <View style={styles.container}>
      <Stack.Toolbar placement="left">
        <Stack.Toolbar.Button icon="xmark" accessibilityLabel={t.common.cancel} onPress={() => router.back()} />
      </Stack.Toolbar>
      <View style={styles.toRow}>
        <Text style={styles.toLabel}>{t.messages.to}</Text>
        <TextInput
          autoFocus
          style={styles.toInput}
          value={to}
          onChangeText={setTo}
          keyboardType="default"
          returnKeyType="next"
          onSubmitEditing={() => to.trim() && open(to)}
        />
      </View>
      <Separator />
      <FlatList
        keyboardShouldPersistTaps="handled"
        data={matches}
        keyExtractor={(m) => `${m.contact.id}-${m.phone.number}`}
        renderItem={({ item }) => (
          <Row onPress={() => open(item.phone.number)} style={styles.match}>
            <Avatar name={item.contact.displayName} size={36} />
            <View style={styles.matchText}>
              <Text style={styles.matchName}>{item.contact.displayName}</Text>
              <Text style={styles.matchNumber}>
                {item.phone.label} {ltr(formatPhone(item.phone.number))}
              </Text>
            </View>
          </Row>
        )}
      />
    </View>
  );
}

const styles = StyleSheet.create({
  container: { flex: 1, backgroundColor: C.background },
  toRow: { flexDirection: 'row', alignItems: 'center', paddingHorizontal: 16, minHeight: 44 },
  toLabel: { fontSize: 17, color: C.secondaryLabel, marginEnd: 6 },
  toInput: { flex: 1, fontSize: 17, color: C.label, paddingVertical: 10, textAlign: 'left' },
  match: { paddingHorizontal: 16, paddingVertical: 8, gap: 12 },
  matchText: { flex: 1 },
  matchName: { fontSize: 17, color: C.label, textAlign: 'left' },
  matchNumber: { fontSize: 13, color: C.secondaryLabel, textAlign: 'left' },
});
