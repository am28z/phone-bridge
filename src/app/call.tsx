import { GlassView } from 'expo-glass-effect';
import * as Haptics from 'expo-haptics';
import { router } from 'expo-router';
import { type SFSymbol, SymbolView } from 'expo-symbols';
import { useEffect, useState } from 'react';
import { Pressable, StyleSheet, Text, useWindowDimensions, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';

import { formatPhone, ltr } from '@/client/phone';
import { useClient } from '@/client/store';
import { useLanguage, useStrings } from '@/i18n';
import { formatDuration } from '@/i18n/format';

import { ClientNative } from '../../modules/phone-bridge';

const KEYS: { digit: string; letters?: string }[] = [
  { digit: '1' },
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

/**
 * The in-call screen, laid out like the iOS 26 Phone call screen. iOS shows its own call
 * screen for CallKit apps only on the lock screen; while unlocked the app opens to this one.
 */
export default function CallScreen() {
  const t = useStrings();
  const lang = useLanguage();
  const insets = useSafeAreaInsets();
  const { width } = useWindowDimensions();
  const call = useClient((s) => s.activeCall);
  const shown = useClient((s) => s.activeCall ?? s.lastCall);
  const [now, setNow] = useState(() => Date.now());
  const [keypad, setKeypad] = useState(false);
  const [digits, setDigits] = useState('');
  const [ended, setEnded] = useState(false);

  useEffect(() => {
    const id = setInterval(() => setNow(Date.now()), 1000);
    return () => clearInterval(id);
  }, []);

  // The call ended (here, on the Android phone, or by the other side): show it briefly, then close.
  useEffect(() => {
    if (call) return;
    const show = setTimeout(() => setEnded(true), 0);
    const close = setTimeout(() => (router.canGoBack() ? router.back() : router.replace('/calls')), 1000);
    return () => {
      clearTimeout(show);
      clearTimeout(close);
    };
  }, [call]);

  const size = Math.min(80, Math.round(width * 0.19));
  const gapX = Math.round(size * 0.42);
  const gapY = Math.round(size * 0.36);
  const keyGap = Math.round(size * 0.36);

  const status = (() => {
    if (ended || !shown) return t.inCall.ended;
    if (shown.state === 'active' && shown.connectedAt) {
      return formatDuration(Math.max(0, Math.floor((now - shown.connectedAt) / 1000)), lang);
    }
    return shown.direction === 'outgoing' && shown.state === 'dialing' ? t.inCall.calling : t.inCall.connecting;
  })();
  const title = keypad && digits ? digits : shown?.name || (shown ? ltr(formatPhone(shown.number)) : '');

  const press = (digit: string) => {
    Haptics.impactAsync(Haptics.ImpactFeedbackStyle.Light);
    setDigits((d) => (d + digit).slice(-24));
    ClientNative?.playDtmf(digit);
  };

  const end = () => {
    Haptics.impactAsync(Haptics.ImpactFeedbackStyle.Medium);
    ClientNative?.endCall();
  };

  return (
    <View style={[styles.root, { paddingTop: insets.top + 36, paddingBottom: insets.bottom + 28 }]}>
      <View style={styles.header}>
        <Text style={styles.status}>{status}</Text>
        <Text style={styles.name} numberOfLines={1} adjustsFontSizeToFit minimumFontScale={0.6}>
          {title}
        </Text>
      </View>

      <View style={styles.controls}>
        {keypad ? (
          <View style={[styles.grid, { width: size * 3 + keyGap * 2, rowGap: Math.round(size * 0.2), columnGap: keyGap }]}>
            {KEYS.map((k) => (
              <Pressable key={k.digit} onPress={() => press(k.digit)} accessibilityLabel={k.digit}>
                {({ pressed }) => (
                  <GlassView style={[styles.circle, { width: size, height: size, borderRadius: size / 2, opacity: pressed ? 0.6 : 1 }]} isInteractive>
                    <Text style={[styles.digit, { fontSize: size * 0.42 }]}>{k.digit}</Text>
                    {k.letters ? <Text style={styles.letters}>{k.letters}</Text> : null}
                  </GlassView>
                )}
              </Pressable>
            ))}
          </View>
        ) : (
          <View style={[styles.grid, { width: size * 3 + gapX * 2, rowGap: gapY, columnGap: gapX }]}>
            <CallButton size={size} symbol="speaker.wave.2.fill" label={t.inCall.speaker} on={!!shown?.speaker}
              onPress={() => shown && ClientNative?.setSpeaker(!shown.speaker)} />
            <CallButton size={size} symbol="video.fill" label={t.inCall.facetime} disabled />
            <CallButton size={size} symbol="mic.slash.fill" label={t.inCall.mute} on={!!shown?.muted}
              onPress={() => shown && ClientNative?.setMuted(!shown.muted)} />
            <CallButton size={size} symbol="ellipsis" label={t.inCall.more} disabled />
            <EndButton size={size} label={t.inCall.end} onPress={end} disabled={!call} />
            <CallButton size={size} symbol="circle.grid.3x3.fill" label={t.inCall.keypad} onPress={() => setKeypad(true)} />
          </View>
        )}
        {keypad ? (
          <View style={[styles.keypadFooter, { width: size * 3 + keyGap * 2 }]}>
            <View style={{ width: size }} />
            <EndButton size={size} onPress={end} disabled={!call} />
            <Pressable style={[styles.hide, { width: size }]} onPress={() => setKeypad(false)}>
              <Text style={styles.hideText}>{t.inCall.hide}</Text>
            </Pressable>
          </View>
        ) : null}
      </View>
    </View>
  );
}

function CallButton(props: { size: number; symbol: SFSymbol; label: string; on?: boolean; disabled?: boolean; onPress?: () => void }) {
  const { size, symbol, label, on, disabled, onPress } = props;
  return (
    <Pressable disabled={disabled} onPress={onPress} accessibilityRole="button" accessibilityLabel={label}
      accessibilityState={{ selected: on, disabled }} style={[styles.item, { width: size, opacity: disabled ? 0.35 : 1 }]}>
      {({ pressed }) => (
        <>
          {on ? (
            <View style={[styles.circle, styles.circleOn, { width: size, height: size, borderRadius: size / 2 }]}>
              <SymbolView name={symbol} size={size * 0.36} tintColor="#000" />
            </View>
          ) : (
            <GlassView style={[styles.circle, { width: size, height: size, borderRadius: size / 2, opacity: pressed ? 0.6 : 1 }]} isInteractive>
              <SymbolView name={symbol} size={size * 0.36} tintColor="#fff" />
            </GlassView>
          )}
          <Text style={styles.label} numberOfLines={1}>{label}</Text>
        </>
      )}
    </Pressable>
  );
}

function EndButton({ size, label, disabled, onPress }: { size: number; label?: string; disabled?: boolean; onPress: () => void }) {
  return (
    <Pressable disabled={disabled} onPress={onPress} accessibilityRole="button" accessibilityLabel={label ?? 'End'}
      style={[styles.item, { width: size }]}>
      {({ pressed }) => (
        <>
          <View style={[styles.circle, styles.end, { width: size, height: size, borderRadius: size / 2, opacity: pressed || disabled ? 0.6 : 1 }]}>
            <SymbolView name="phone.down.fill" size={size * 0.4} tintColor="#fff" />
          </View>
          {label ? <Text style={styles.label}>{label}</Text> : null}
        </>
      )}
    </Pressable>
  );
}

const styles = StyleSheet.create({
  root: { flex: 1, backgroundColor: '#16171b', justifyContent: 'space-between' },
  header: { alignItems: 'center', paddingHorizontal: 24, gap: 6 },
  status: { color: 'rgba(235,235,245,0.7)', fontSize: 17, fontVariant: ['tabular-nums'] },
  name: { color: '#fff', fontSize: 34, fontWeight: '600', textAlign: 'center' },
  controls: { alignItems: 'center', gap: 28 },
  grid: { flexDirection: 'row', flexWrap: 'wrap', direction: 'ltr' },
  item: { alignItems: 'center', gap: 8 },
  circle: { alignItems: 'center', justifyContent: 'center', overflow: 'hidden' },
  circleOn: { backgroundColor: '#fff' },
  end: { backgroundColor: '#FF3B30' },
  label: { color: '#fff', fontSize: 13, fontWeight: '500' },
  digit: { color: '#fff', fontWeight: '400' },
  letters: { color: 'rgba(255,255,255,0.8)', fontSize: 10, fontWeight: '600', letterSpacing: 1.5 },
  keypadFooter: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center', direction: 'ltr' },
  hide: { alignItems: 'center' },
  hideText: { color: '#fff', fontSize: 17 },
});
