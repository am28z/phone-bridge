import * as Clipboard from 'expo-clipboard';
import * as Haptics from 'expo-haptics';
import { router } from 'expo-router';
import { SymbolView } from 'expo-symbols';
import { useState } from 'react';
import { Pressable, StyleSheet, Text, useWindowDimensions, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';

import { bridge } from '@/client/bridge';
import { toE164 } from '@/client/phone';
import { useContactLookup } from '@/client/useContactName';
import { useStrings } from '@/i18n';
import { C } from '@/ui/colors';

/** Height of the floating tab bar plus the gateway accessory above it (iOS 26). */
const TAB_BAR_AND_ACCESSORY = 104;

const KEYS: { digit: string; letters?: string }[] = [
  { digit: '1', letters: ' ' },
  { digit: '2', letters: 'ABC' },
  { digit: '3', letters: 'DEF' },
  { digit: '4', letters: 'GHI' },
  { digit: '5', letters: 'JKL' },
  { digit: '6', letters: 'MNO' },
  { digit: '7', letters: 'PQRS' },
  { digit: '8', letters: 'TUV' },
  { digit: '9', letters: 'WXYZ' },
  { digit: '*' },
  { digit: '0', letters: '+' },
  { digit: '#' },
];

/** Dial pad laid out like the iOS 26 Phone keypad. It always runs left-to-right, as on iOS. */
export default function KeypadScreen() {
  const t = useStrings();
  const { width } = useWindowDimensions();
  const insets = useSafeAreaInsets();
  const lookup = useContactLookup();
  const [number, setNumber] = useState('');
  const size = Math.min(86, Math.round(width * 0.2));
  const gapX = Math.round(size * 0.36);
  const gapY = Math.round(size * 0.2);
  const name = number.length >= 7 ? lookup(number) : null;

  const press = (digit: string) => {
    Haptics.impactAsync(Haptics.ImpactFeedbackStyle.Light);
    setNumber((n) => (n + digit).slice(0, 32));
  };

  const call = async () => {
    if (!number) {
      return;
    }
    Haptics.impactAsync(Haptics.ImpactFeedbackStyle.Medium);
    bridge.dial(toE164(number));
  };

  const paste = async () => {
    const text = (await Clipboard.getStringAsync()).replace(/[^\d+*#]/g, '');
    if (text) setNumber(text.slice(0, 32));
  };

  return (
    <View
      style={[styles.container, { paddingTop: insets.top, paddingBottom: insets.bottom + TAB_BAR_AND_ACCESSORY + 12 }]}>
      <View style={styles.display}>
        <Pressable onLongPress={paste} delayLongPress={350}>
          <Text style={styles.number} numberOfLines={1} adjustsFontSizeToFit minimumFontScale={0.5}>
            {number}
          </Text>
        </Pressable>
        {number ? (
          name ? (
            <Text style={styles.match}>{name}</Text>
          ) : (
            <Pressable onPress={() => router.push('/contacts')}>
              <Text style={styles.addNumber}>{t.keypad.addNumber}</Text>
            </Pressable>
          )
        ) : null}
      </View>
      <View style={[styles.grid, { width: size * 3 + gapX * 2, rowGap: gapY, columnGap: gapX }]}>
        {KEYS.map((k) => (
          <Key key={k.digit} size={size} digit={k.digit} letters={k.letters} onPress={press} />
        ))}
        <View style={{ width: size, height: size }} />
        <Pressable
          onPress={call}
          accessibilityLabel={t.common.call}
          style={({ pressed }) => [
            styles.call,
            { width: size, height: size, borderRadius: size / 2, opacity: pressed ? 0.7 : 1 },
          ]}>
          <SymbolView name="phone.fill" size={size * 0.4} tintColor="#FFFFFF" />
        </Pressable>
        <View style={{ width: size, height: size, alignItems: 'center', justifyContent: 'center' }}>
          {number ? (
            <Pressable
              onPress={() => setNumber((n) => n.slice(0, -1))}
              onLongPress={() => setNumber('')}
              hitSlop={16}
              accessibilityLabel={t.keypad.delete}>
              <SymbolView name="delete.backward" size={size * 0.34} tintColor={C.label} />
            </Pressable>
          ) : null}
        </View>
      </View>
    </View>
  );
}

function Key({
  size,
  digit,
  letters,
  onPress,
}: {
  size: number;
  digit: string;
  letters?: string;
  onPress: (d: string) => void;
}) {
  return (
    <Pressable
      onPress={() => onPress(digit)}
      onLongPress={digit === '0' ? () => onPress('+') : undefined}
      accessibilityLabel={digit}
      style={({ pressed }) => [
        styles.key,
        { width: size, height: size, borderRadius: size / 2, backgroundColor: pressed ? C.fillStrong : C.fill },
      ]}>
      <Text
        allowFontScaling={false}
        style={[styles.digit, { fontSize: digit === '*' ? size * 0.55 : size * 0.44, marginTop: digit === '*' ? size * 0.12 : 0 }]}>
        {digit}
      </Text>
      {letters ? (
        <Text allowFontScaling={false} style={[styles.letters, { fontSize: size * 0.12 }]}>
          {letters}
        </Text>
      ) : null}
    </Pressable>
  );
}

const styles = StyleSheet.create({
  container: { flex: 1, alignItems: 'center', justifyContent: 'flex-end', direction: 'ltr' },
  display: { flex: 1, width: '100%', alignItems: 'center', justifyContent: 'center', paddingHorizontal: 24, minHeight: 120 },
  number: { fontSize: 38, color: C.label, fontWeight: '400', letterSpacing: 1 },
  match: { fontSize: 17, color: C.secondaryLabel, marginTop: 6 },
  addNumber: { fontSize: 17, color: C.blue, marginTop: 6 },
  grid: { flexDirection: 'row', flexWrap: 'wrap', direction: 'ltr' },
  key: { alignItems: 'center', justifyContent: 'center' },
  digit: { color: C.label, fontWeight: '400', lineHeight: undefined },
  letters: { color: C.label, fontWeight: '700', letterSpacing: 2, marginTop: -2 },
  call: { backgroundColor: C.green, alignItems: 'center', justifyContent: 'center' },
});
