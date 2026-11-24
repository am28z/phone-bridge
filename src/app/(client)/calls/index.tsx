import * as Haptics from 'expo-haptics';
import { Stack } from 'expo-router';
import { SymbolView } from 'expo-symbols';
import { useMemo, useState } from 'react';
import { ActionSheetIOS, FlatList, Pressable, StyleSheet, Text, View } from 'react-native';

import { bridge } from '@/client/bridge';
import { formatPhone, ltr } from '@/client/phone';
import { useClient } from '@/client/store';
import type { CallLogEntry } from '@/client/types';
import { useContactLookup } from '@/client/useContactName';
import { useLanguage, useStrings } from '@/i18n';
import { formatDuration, formatListDate } from '@/i18n/format';
import { Avatar } from '@/ui/Avatar';
import { C } from '@/ui/colors';
import { Welcome } from '@/ui/Welcome';
import { largeTitleListProps } from '@/ui/rtl';
import { Row, Separator } from '@/ui/Row';

export default function CallsScreen() {
  const t = useStrings();
  const unpaired = useClient((s) => s.connection === 'unpaired' && !s.demo);
  const callLog = useClient((s) => s.callLog);
  const lookup = useContactLookup();
  const [missedOnly, setMissedOnly] = useState(false);

  const data = useMemo(
    () =>
      [...callLog]
        .filter((c) => !missedOnly || c.kind === 'missed')
        .sort((a, b) => b.timestamp - a.timestamp),
    [callLog, missedOnly],
  );

  if (unpaired) return <Welcome />;

  return (
    <>
      <Stack.Toolbar placement="right">
        <Stack.Toolbar.Menu icon="line.3.horizontal.decrease" accessibilityLabel={t.calls.filter}>
          <Stack.Toolbar.MenuAction icon="phone" isOn={!missedOnly} onPress={() => setMissedOnly(false)}>
            {t.calls.filterAll}
          </Stack.Toolbar.MenuAction>
          <Stack.Toolbar.MenuAction icon="phone.arrow.down.left" isOn={missedOnly} onPress={() => setMissedOnly(true)}>
            {t.calls.filterMissed}
          </Stack.Toolbar.MenuAction>
        </Stack.Toolbar.Menu>
      </Stack.Toolbar>
      <FlatList
        {...largeTitleListProps()}
        contentInsetAdjustmentBehavior="automatic"
        data={data}
        keyExtractor={(c) => c.id}
        renderItem={({ item }) => <CallRow entry={item} name={lookup(item.number)} />}
        ListEmptyComponent={<Text style={styles.empty}>{t.calls.empty}</Text>}
      />
    </>
  );
}

function CallRow({ entry, name }: { entry: CallLogEntry; name: string | null }) {
  const t = useStrings();
  const lang = useLanguage();
  const missed = entry.kind === 'missed';
  const number = ltr(formatPhone(entry.number));
  const kindLabel = t.calls[entry.kind];
  const detail = entry.durationSec > 0 ? `${kindLabel} · ${formatDuration(entry.durationSec, lang)}` : kindLabel;

  const callBack = () => {
    Haptics.impactAsync(Haptics.ImpactFeedbackStyle.Light);
    bridge.dial(entry.number, entry.simSlot);
  };

  const showInfo = () => {
    ActionSheetIOS.showActionSheetWithOptions(
      {
        title: name ?? number,
        message: `${number}\n${detail}`,
        options: [t.common.call, t.common.message, t.common.cancel],
        cancelButtonIndex: 2,
      },
      (i) => {
        if (i === 0) callBack();
      },
    );
  };

  return (
    <Row onPress={callBack} style={styles.row}>
      <Avatar name={name} size={40} />
      <View style={styles.body}>
        <View style={styles.content}>
          <View style={styles.text}>
            <Text style={[styles.name, missed && { color: C.red }]} numberOfLines={1}>
              {name ?? number}
            </Text>
            <View style={styles.subtitle}>
              {entry.kind === 'outgoing' ? (
                <SymbolView name="phone.arrow.up.right.fill" size={11} tintColor={C.secondaryLabel} />
              ) : null}
              <Text style={styles.label} numberOfLines={1}>
                {name ? t.calls.mobile : t.calls.unknown}
              </Text>
            </View>
          </View>
          <Text style={styles.date}>{formatListDate(entry.timestamp, lang, t.common.yesterday)}</Text>
          <Pressable onPress={showInfo} hitSlop={10} accessibilityLabel={t.calls.info}>
            <SymbolView name="info.circle" size={22} tintColor={C.blue} />
          </Pressable>
        </View>
        <Separator />
      </View>
    </Row>
  );
}

const styles = StyleSheet.create({
  row: { paddingStart: 16 },
  body: { flex: 1, marginStart: 12, alignSelf: 'stretch', justifyContent: 'space-between' },
  content: { flexDirection: 'row', alignItems: 'center', gap: 10, paddingEnd: 16, minHeight: 62, paddingVertical: 8 },
  text: { flex: 1 },
  name: { fontSize: 17, fontWeight: '600', color: C.label, textAlign: 'left' },
  subtitle: { flexDirection: 'row', alignItems: 'center', gap: 4, marginTop: 1 },
  label: { fontSize: 15, color: C.secondaryLabel, textAlign: 'left' },
  date: { fontSize: 15, color: C.secondaryLabel },
  empty: { textAlign: 'center', marginTop: 120, fontSize: 17, color: C.secondaryLabel },
});
