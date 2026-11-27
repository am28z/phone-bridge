import { router, Stack } from 'expo-router';
import { SymbolView } from 'expo-symbols';
import { useMemo, useState } from 'react';
import { FlatList, StyleSheet, Text, View } from 'react-native';

import { bridge } from '@/client/bridge';
import { formatPhone, ltr } from '@/client/phone';
import { selectConversations, useClient } from '@/client/store';
import type { Conversation } from '@/client/types';
import { useContactLookup } from '@/client/useContactName';
import { useLanguage, useStrings } from '@/i18n';
import { formatListDate } from '@/i18n/format';
import { Avatar } from '@/ui/Avatar';
import { C } from '@/ui/colors';
import { Welcome } from '@/ui/Welcome';
import { largeTitleListProps } from '@/ui/rtl';
import { Row, Separator } from '@/ui/Row';

type Filter = 'all' | 'unread' | 'known' | 'unknown';

export default function MessagesScreen() {
  const t = useStrings();
  const unpaired = useClient((s) => s.connection === 'unpaired' && !s.demo);
  const conversations = useClient(selectConversations);
  const lookup = useContactLookup();
  const [query, setQuery] = useState('');
  const [filter, setFilter] = useState<Filter>('all');

  const data = useMemo(() => {
    const q = query.trim().toLowerCase();
    return conversations.filter((c) => {
      const name = lookup(c.address);
      if (filter === 'unread' && c.unreadCount === 0) return false;
      if (filter === 'known' && !name) return false;
      if (filter === 'unknown' && name) return false;
      if (!q) return true;
      return (
        (name ?? '').toLowerCase().includes(q) ||
        c.address.toLowerCase().includes(q) ||
        c.lastMessage.body.toLowerCase().includes(q)
      );
    });
  }, [conversations, query, filter, lookup]);

  if (unpaired) return <Welcome />;

  return (
    <>
      <Stack.SearchBar
        placeholder={t.common.search}
        onChangeText={(e) => setQuery(e.nativeEvent.text)}
        onCancelButtonPress={() => setQuery('')}
      />
      <Stack.Toolbar placement="right">
        <Stack.Toolbar.Menu icon="line.3.horizontal.decrease" accessibilityLabel={t.messages.filter}>
          <Stack.Toolbar.MenuAction icon="tray" isOn={filter === 'all'} onPress={() => setFilter('all')}>
            {t.messages.filterAll}
          </Stack.Toolbar.MenuAction>
          <Stack.Toolbar.MenuAction
            icon="message.badge"
            isOn={filter === 'unread'}
            onPress={() => setFilter('unread')}>
            {t.messages.filterUnread}
          </Stack.Toolbar.MenuAction>
          <Stack.Toolbar.MenuAction
            icon="person.crop.circle.badge.checkmark"
            isOn={filter === 'known'}
            onPress={() => setFilter('known')}>
            {t.messages.filterKnown}
          </Stack.Toolbar.MenuAction>
          <Stack.Toolbar.MenuAction
            icon="person.crop.circle.badge.questionmark"
            isOn={filter === 'unknown'}
            onPress={() => setFilter('unknown')}>
            {t.messages.filterUnknown}
          </Stack.Toolbar.MenuAction>
        </Stack.Toolbar.Menu>
        <Stack.Toolbar.Button
          icon="square.and.pencil"
          accessibilityLabel={t.messages.newMessage}
          onPress={() => router.push('/compose')}
        />
      </Stack.Toolbar>
      <FlatList
        {...largeTitleListProps()}
        contentInsetAdjustmentBehavior="automatic"
        keyboardDismissMode="on-drag"
        data={data}
        keyExtractor={(c) => c.threadId}
        renderItem={({ item }) => <ConversationRow conversation={item} name={lookup(item.address)} />}
        ListEmptyComponent={<Text style={styles.empty}>{t.messages.empty}</Text>}
      />
    </>
  );
}

function ConversationRow({ conversation, name }: { conversation: Conversation; name: string | null }) {
  const t = useStrings();
  const lang = useLanguage();
  const unread = conversation.unreadCount > 0;
  const title = name ?? ltr(formatPhone(conversation.address));
  return (
    <Row
      onPress={() => {
        bridge.markThreadRead(conversation.threadId);
        router.push({ pathname: '/conversation/[threadId]', params: { threadId: conversation.threadId } });
      }}>
      <View style={styles.dotGutter}>{unread ? <View style={styles.dot} /> : null}</View>
      <Avatar name={name} size={45} />
      <View style={styles.body}>
        <View style={styles.content}>
          <View style={styles.titleLine}>
            <Text style={styles.name} numberOfLines={1}>
              {title}
            </Text>
            <Text style={styles.date}>
              {formatListDate(conversation.lastMessage.timestamp, lang, t.common.yesterday)}
            </Text>
            <SymbolView name="chevron.forward" size={13} tintColor={C.tertiaryLabel} weight="semibold" />
          </View>
          <Text style={styles.preview} numberOfLines={2}>
            {conversation.lastMessage.body}
          </Text>
        </View>
        <Separator trailing={16} />
      </View>
    </Row>
  );
}

const styles = StyleSheet.create({
  dotGutter: { width: 26, alignItems: 'center' },
  dot: { width: 10, height: 10, borderRadius: 5, backgroundColor: C.blue },
  body: { flex: 1, marginStart: 12, alignSelf: 'stretch', justifyContent: 'space-between' },
  // iOS 27 Messages rows are 93 points tall whatever the preview length; the name stays put.
  content: { paddingTop: 12, paddingBottom: 12, paddingEnd: 16, minHeight: 92 },
  titleLine: { flexDirection: 'row', alignItems: 'center', gap: 6 },
  name: { flex: 1, fontSize: 17, fontWeight: '600', color: C.label, textAlign: 'left' },
  date: { fontSize: 15, color: C.secondaryLabel },
  preview: { marginTop: 2, fontSize: 15, lineHeight: 20, color: C.secondaryLabel, textAlign: 'left' },
  empty: { textAlign: 'center', marginTop: 120, fontSize: 17, color: C.secondaryLabel },
});
