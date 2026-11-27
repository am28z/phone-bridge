import * as Haptics from 'expo-haptics';
import { router, Stack } from 'expo-router';
import { useCallback, useMemo, useRef, useState } from 'react';
import { SectionList, StyleSheet, Text, useWindowDimensions, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';

import { useClient } from '@/client/store';
import type { Contact } from '@/client/types';
import { useLanguage, useStrings } from '@/i18n';
import { formatNumber } from '@/i18n/format';
import { Avatar } from '@/ui/Avatar';
import { C } from '@/ui/colors';
import { Welcome } from '@/ui/Welcome';
import { largeTitleListProps } from '@/ui/rtl';
import { Row, Separator } from '@/ui/Row';

// Measured in iOS 27 Contacts at the default text size.
const ROW_HEIGHT = 65;
const HEADER_HEIGHT = 40;
const AVATAR = 45;
const LEADING = 18;
const TEXT_INSET = LEADING + AVATAR + 11;
const INDEX_ITEM = 13.7;

const ALPHABET = {
  en: [...'ABCDEFGHIJKLMNOPQRSTUVWXYZ'],
  fa: [...'آابپتثجچحخدذرزژسشصضطظعغفقکگلمنوهی'],
};

type Section = { title: string; data: Contact[] };

export default function ContactsScreen() {
  const t = useStrings();
  const unpaired = useClient((s) => s.connection === 'unpaired' && !s.demo);
  const lang = useLanguage();
  const contacts = useClient((s) => s.contacts);
  const [query, setQuery] = useState('');
  const { fontScale } = useWindowDimensions();
  const list = useRef<SectionList<Contact, Section>>(null);
  const scale = Math.max(1, fontScale);
  const rowHeight = Math.round(ROW_HEIGHT * scale);
  const headerHeight = Math.round(HEADER_HEIGHT * scale);

  const sections = useMemo<Section[]>(() => {
    const q = query.trim().toLowerCase();
    const sorted = contacts
      .filter((c) => !q || c.displayName.toLowerCase().includes(q) || c.phones.some((p) => p.number.includes(q)))
      .sort((a, b) => a.displayName.localeCompare(b.displayName, lang));
    const groups = new Map<string, Contact[]>();
    for (const c of sorted) {
      const first = [...c.displayName.trim()][0] ?? '#';
      const key = /\p{L}/u.test(first) ? first.toLocaleUpperCase(lang) : '#';
      const group = groups.get(key);
      if (group) group.push(c);
      else groups.set(key, [c]);
    }
    return [...groups.entries()].map(([title, data]) => ({ title, data }));
  }, [contacts, query, lang]);

  // Fixed heights let the index jump to sections that have not been rendered yet.
  const getItemLayout = useMemo(() => {
    const layout: { length: number; offset: number }[] = [];
    let offset = 0;
    for (const section of sections) {
      layout.push({ length: headerHeight, offset });
      offset += headerHeight;
      for (let i = 0; i < section.data.length; i++) {
        layout.push({ length: rowHeight, offset });
        offset += rowHeight;
      }
      layout.push({ length: 0, offset });
    }
    return (_: unknown, index: number) => ({ ...(layout[index] ?? { length: 0, offset }), index });
  }, [sections, rowHeight, headerHeight]);

  const jumpTo = useCallback(
    (letter: string) => {
      if (sections.length === 0) return;
      let index = sections.findIndex((s) => s.title.localeCompare(letter, lang) >= 0);
      if (letter === '#') index = sections.findIndex((s) => s.title === '#');
      if (index < 0) index = sections.length - 1;
      list.current?.scrollToLocation({ sectionIndex: index, itemIndex: 0, animated: false, viewPosition: 0 });
    },
    [sections, lang],
  );

  if (unpaired) return <Welcome />;

  return (
    <>
      <Stack.SearchBar
        placeholder={t.common.search}
        onChangeText={(e) => setQuery(e.nativeEvent.text)}
        onCancelButtonPress={() => setQuery('')}
      />
      <SectionList
        ref={list}
        {...largeTitleListProps()}
        contentInsetAdjustmentBehavior="automatic"
        keyboardDismissMode="on-drag"
        sections={sections}
        keyExtractor={(c) => c.id}
        getItemLayout={getItemLayout}
        stickySectionHeadersEnabled
        showsVerticalScrollIndicator={false}
        renderSectionHeader={({ section }) => (
          <View style={[styles.header, { height: headerHeight }]}>
            <Text style={styles.headerText}>{section.title}</Text>
            <Separator inset={LEADING} trailing={16} />
          </View>
        )}
        renderItem={({ item, index, section }) => (
          <ContactRow contact={item} height={rowHeight} last={index === section.data.length - 1} />
        )}
        ListFooterComponent={
          contacts.length > 0 ? (
            <Text style={styles.footer}>{t.contacts.count(formatNumber(contacts.length, lang))}</Text>
          ) : undefined
        }
        ListEmptyComponent={<Text style={styles.empty}>{t.contacts.empty}</Text>}
      />
      {sections.length > 1 && !query ? (
        <SectionIndex titles={sections.map((s) => s.title)} alphabet={ALPHABET[lang]} onSelect={jumpTo} />
      ) : null}
    </>
  );
}

function ContactRow({ contact, height, last }: { contact: Contact; height: number; last: boolean }) {
  return (
    <View style={{ height }}>
      <Row onPress={() => router.push({ pathname: '/contact', params: { id: contact.id } })} style={styles.row}>
        <Avatar name={contact.displayName} size={AVATAR} />
        <Text style={styles.name} numberOfLines={1}>
          {contact.displayName}
        </Text>
      </Row>
      {!last ? <Separator inset={TEXT_INSET} trailing={16} /> : null}
    </View>
  );
}

/**
 * The A to Z strip on the trailing edge, as in Contacts. It lists the alphabet of the app
 * language plus any section in another script, and thins itself out with dots when the
 * letters do not fit. Touching or dragging over a letter jumps to that section.
 */
function SectionIndex({ titles, alphabet, onSelect }: { titles: string[]; alphabet: string[]; onSelect: (letter: string) => void }) {
  const insets = useSafeAreaInsets();
  const { height: windowHeight } = useWindowDimensions();
  const lastLetter = useRef<string | null>(null);

  const letters = useMemo(() => {
    const extra = titles.filter((title) => title !== '#' && !alphabet.includes(title));
    const all = [...alphabet, ...extra, '#'];
    const available = windowHeight - insets.top - 97 - insets.bottom - 8;
    const fit = Math.max(5, Math.floor(available / INDEX_ITEM));
    if (all.length <= fit) return all;
    // Keep every nth letter and put a dot between them, like the system index.
    const keep = Math.max(2, Math.floor((fit + 1) / 2));
    const out: string[] = [];
    for (let i = 0; i < keep; i++) {
      out.push(all[Math.round((i * (all.length - 1)) / (keep - 1))]);
      if (i < keep - 1) out.push('•');
    }
    return out;
  }, [titles, alphabet, windowHeight, insets.top, insets.bottom]);

  const select = (y: number) => {
    const index = Math.min(letters.length - 1, Math.max(0, Math.floor(y / INDEX_ITEM)));
    let letter = letters[index];
    if (letter === '•') letter = letters[index + 1] ?? letters[index - 1];
    if (!letter || letter === lastLetter.current) return;
    lastLetter.current = letter;
    Haptics.selectionAsync();
    onSelect(letter);
  };

  // Centre the strip in the visible list: below the large title and above the tab bar. Inside
  // the tabs, the bottom safe-area inset already includes the tab bar and its accessory.
  const top = insets.top + 97;
  const bottom = insets.bottom + 8;
  return (
    <View pointerEvents="box-none" style={[styles.indexArea, { top, bottom }]}>
      <View
        style={styles.index}
        accessibilityRole="adjustable"
        onStartShouldSetResponder={() => true}
        onMoveShouldSetResponder={() => true}
        onResponderGrant={(e) => select(e.nativeEvent.locationY)}
        onResponderMove={(e) => select(e.nativeEvent.locationY)}
        onResponderRelease={() => {
          lastLetter.current = null;
        }}>
        {letters.map((letter, i) => (
          <Text key={`${letter}-${i}`} allowFontScaling={false} style={styles.indexLetter}>
            {letter}
          </Text>
        ))}
      </View>
    </View>
  );
}

const styles = StyleSheet.create({
  header: { backgroundColor: C.background, justifyContent: 'flex-end' },
  headerText: {
    flex: 1,
    fontSize: 15,
    color: C.secondaryLabel,
    paddingStart: LEADING + 1,
    textAlign: 'left',
    textAlignVertical: 'center',
    lineHeight: 20,
    paddingTop: 10,
  },
  row: { flex: 1, paddingStart: LEADING, paddingEnd: 28, gap: 11 },
  name: { flex: 1, fontSize: 17, fontWeight: '600', color: C.label, textAlign: 'left' },
  footer: { textAlign: 'center', color: C.secondaryLabel, fontSize: 15, paddingVertical: 20 },
  empty: { textAlign: 'center', marginTop: 120, fontSize: 17, color: C.secondaryLabel },
  indexArea: { position: 'absolute', end: 0, justifyContent: 'center' },
  index: { width: 15, alignItems: 'center' },
  indexLetter: { height: INDEX_ITEM, lineHeight: INDEX_ITEM, fontSize: 11, fontWeight: '600', color: C.blue, textAlign: 'center' },
});
