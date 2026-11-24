import { router, Stack } from 'expo-router';
import { useMemo, useState } from 'react';
import { ActionSheetIOS, SectionList, StyleSheet, Text, View } from 'react-native';

import { bridge } from '@/client/bridge';
import { formatPhone, ltr, toE164 } from '@/client/phone';
import { useClient } from '@/client/store';
import type { Contact } from '@/client/types';
import { useLanguage, useStrings } from '@/i18n';
import { formatNumber } from '@/i18n/format';
import { C } from '@/ui/colors';
import { Welcome } from '@/ui/Welcome';
import { largeTitleListProps } from '@/ui/rtl';
import { Row, Separator } from '@/ui/Row';

export default function ContactsScreen() {
  const t = useStrings();
  const unpaired = useClient((s) => s.connection === 'unpaired' && !s.demo);
  const lang = useLanguage();
  const contacts = useClient((s) => s.contacts);
  const [query, setQuery] = useState('');

  const sections = useMemo(() => {
    const q = query.trim().toLowerCase();
    const sorted = contacts
      .filter((c) => !q || c.displayName.toLowerCase().includes(q) || c.phones.some((p) => p.number.includes(q)))
      .sort((a, b) => a.displayName.localeCompare(b.displayName, lang));
    const groups = new Map<string, Contact[]>();
    for (const c of sorted) {
      const first = [...c.displayName.trim()][0] ?? '#';
      const key = /\p{L}/u.test(first) ? first.toLocaleUpperCase(lang) : '#';
      groups.set(key, [...(groups.get(key) ?? []), c]);
    }
    return [...groups.entries()].map(([title, data]) => ({ title, data }));
  }, [contacts, query, lang]);

  if (unpaired) return <Welcome />;

  return (
    <>
      <Stack.SearchBar
        placeholder={t.common.search}
        onChangeText={(e) => setQuery(e.nativeEvent.text)}
        onCancelButtonPress={() => setQuery('')}
      />
      <SectionList
        {...largeTitleListProps()}
        contentInsetAdjustmentBehavior="automatic"
        keyboardDismissMode="on-drag"
        sections={sections}
        keyExtractor={(c) => c.id}
        stickySectionHeadersEnabled
        renderSectionHeader={({ section }) => <Text style={styles.header}>{section.title}</Text>}
        renderItem={({ item, index, section }) => (
          <ContactRow contact={item} last={index === section.data.length - 1} />
        )}
        ListFooterComponent={
          contacts.length > 0 ? (
            <Text style={styles.footer}>{t.contacts.count(formatNumber(contacts.length, lang))}</Text>
          ) : undefined
        }
        ListEmptyComponent={<Text style={styles.empty}>{t.contacts.empty}</Text>}
      />
    </>
  );
}

function ContactRow({ contact, last }: { contact: Contact; last: boolean }) {
  const t = useStrings();
  const open = () => {
    const numbers = contact.phones.map((p) => `${p.label} ${ltr(formatPhone(p.number))}`);
    ActionSheetIOS.showActionSheetWithOptions(
      {
        title: contact.displayName,
        message: numbers.join('\n'),
        options: [t.common.call, t.common.message, t.common.cancel],
        cancelButtonIndex: 2,
      },
      (i) => {
        const number = contact.phones[0]?.number;
        if (!number) return;
        if (i === 0) bridge.dial(number);
        if (i === 1) {
          router.push({ pathname: '/conversation/[threadId]', params: { threadId: `t-${toE164(number)}` } });
        }
      },
    );
  };
  return (
    <View>
      <Row onPress={open} style={styles.row}>
        <Text style={styles.name} numberOfLines={1}>
          {contact.displayName}
        </Text>
      </Row>
      {!last ? <Separator inset={20} /> : null}
    </View>
  );
}

const styles = StyleSheet.create({
  header: {
    fontSize: 15,
    fontWeight: '600',
    color: C.secondaryLabel,
    paddingHorizontal: 20,
    paddingVertical: 4,
    backgroundColor: C.background,
    textAlign: 'left',
  },
  row: { paddingHorizontal: 20, minHeight: 44 },
  name: { flex: 1, fontSize: 17, color: C.label, textAlign: 'left' },
  footer: { textAlign: 'center', color: C.secondaryLabel, fontSize: 15, paddingVertical: 20 },
  empty: { textAlign: 'center', marginTop: 120, fontSize: 17, color: C.secondaryLabel },
});
