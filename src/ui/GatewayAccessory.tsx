import { router } from 'expo-router';
import { NativeTabs } from 'expo-router/native-tabs';
import { SymbolView, type SFSymbol } from 'expo-symbols';
import { Pressable, StyleSheet, Text, View } from 'react-native';

import { useClient } from '@/client/store';
import type { ConnectionState, GatewayStatus } from '@/client/types';
import { useLanguage, useStrings } from '@/i18n';
import { formatNumber } from '@/i18n/format';

import { C } from './colors';

/** Tab bar accessory (iOS 26) showing the gateway phone's link, battery and signal at a glance. */
export function GatewayAccessory() {
  const t = useStrings();
  const lang = useLanguage();
  const placement = NativeTabs.BottomAccessory.usePlacement();
  const connection = useClient((s) => s.connection);
  const gateway = useClient((s) => s.gateway);
  const demo = useClient((s) => s.demo);
  const inline = placement === 'inline';
  const sim = gateway?.sims[0];

  return (
    <Pressable style={styles.container} onPress={() => router.push('/settings')}>
      <SymbolView name={linkSymbol(connection)} size={inline ? 15 : 17} tintColor={linkColor(connection)} />
      <View style={styles.text}>
        <Text style={styles.title} numberOfLines={1} maxFontSizeMultiplier={1.25}>
          {gateway?.deviceName ?? t.status.unpaired}
        </Text>
        {!inline ? (
          <Text style={styles.subtitle} numberOfLines={1} maxFontSizeMultiplier={1.25}>
            {[connection === 'unpaired' ? t.welcome.pair : statusLabel(connection, t), demo ? t.status.demo : null, sim?.carrierName, gateway?.hotspotEnabled ? t.status.hotspotOn : null]
              .filter(Boolean)
              .join(' · ')}
          </Text>
        ) : null}
      </View>
      {gateway && connection === 'connected' ? <Meters gateway={gateway} lang={lang} /> : null}
    </Pressable>
  );
}

function Meters({ gateway, lang }: { gateway: GatewayStatus; lang: 'en' | 'fa' }) {
  const sim = gateway.sims[0];
  return (
    <View style={styles.meters}>
      {sim ? (
        <SignalBars level={sim.signalLevel} />
      ) : null}
      <Text style={styles.battery} maxFontSizeMultiplier={1.25}>{formatNumber(gateway.batteryPercent, lang)}%</Text>
      <SymbolView name={batterySymbol(gateway)} size={18} tintColor={gateway.batteryPercent <= 20 ? C.red : C.label} />
    </View>
  );
}

/** Four status-bar style bars; unlit bars use the tertiary label color. */
function SignalBars({ level }: { level: number }) {
  return (
    <View style={styles.bars} accessibilityLabel={`${level}/4`}>
      {[0, 1, 2, 3].map((i) => (
        <View
          key={i}
          style={[styles.bar, { height: 4 + i * 2.5, backgroundColor: i < level ? C.label : C.tertiaryLabel }]}
        />
      ))}
    </View>
  );
}

function statusLabel(c: ConnectionState, t: ReturnType<typeof useStrings>) {
  return t.status[c];
}

function linkSymbol(c: ConnectionState): SFSymbol {
  if (c === 'connected') return 'iphone.radiowaves.left.and.right';
  if (c === 'unpaired') return 'qrcode.viewfinder';
  return 'iphone.slash';
}

function linkColor(c: ConnectionState) {
  if (c === 'connected') return C.green;
  if (c === 'unpaired') return C.blue;
  return C.secondaryLabel;
}

function batterySymbol(g: GatewayStatus): SFSymbol {
  if (g.charging) return 'battery.100percent.bolt';
  if (g.batteryPercent > 87) return 'battery.100percent';
  if (g.batteryPercent > 62) return 'battery.75percent';
  if (g.batteryPercent > 37) return 'battery.50percent';
  if (g.batteryPercent > 12) return 'battery.25percent';
  return 'battery.0percent';
}

const styles = StyleSheet.create({
  container: { flex: 1, flexDirection: 'row', alignItems: 'center', paddingHorizontal: 16, gap: 10 },
  text: { flex: 1 },
  title: { fontSize: 15, fontWeight: '600', color: C.label, textAlign: 'left' },
  subtitle: { fontSize: 12, color: C.secondaryLabel, textAlign: 'left' },
  meters: { flexDirection: 'row', alignItems: 'center', gap: 6 },
  bars: { flexDirection: 'row', alignItems: 'flex-end', gap: 1.5, height: 12 },
  bar: { width: 3, borderRadius: 1 },
  battery: { fontSize: 13, fontWeight: '500', color: C.label, fontVariant: ['tabular-nums'] },
});
