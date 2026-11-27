import * as Clipboard from 'expo-clipboard';
import { Stack } from 'expo-router';
import { useCallback, useEffect, useState } from 'react';
import {
  Image,
  PermissionsAndroid,
  type Permission,
  PlatformColor,
  Pressable,
  ScrollView,
  StyleSheet,
  Text,
  View,
} from 'react-native';

import { useGatewayStrings } from '@/gateway/strings';

import { GatewayNative, type GatewayState } from '../../../modules/phone-bridge';

/** Material You colors from the phone's wallpaper palette (Android 12+). */
const M = {
  surface: PlatformColor('@android:color/system_neutral1_10'),
  card: PlatformColor('@android:color/system_neutral2_50'),
  onSurface: PlatformColor('@android:color/system_neutral1_900'),
  muted: PlatformColor('@android:color/system_neutral2_700'),
  primary: PlatformColor('@android:color/system_accent1_600'),
  onPrimary: PlatformColor('@android:color/system_accent1_0'),
  tonal: PlatformColor('@android:color/system_accent2_100'),
  onTonal: PlatformColor('@android:color/system_accent2_900'),
  good: PlatformColor('@android:color/system_accent3_600'),
};

export default function GatewayHome() {
  const t = useGatewayStrings();
  const [state, setState] = useState<GatewayState | null>(null);
  const [missing, setMissing] = useState<string[]>([]);
  const [battery, setBattery] = useState(false);
  const [qr, setQr] = useState<{ uri: string; qrPng: string } | null>(null);
  const [logs, setLogs] = useState<string[]>([]);
  const [copied, setCopied] = useState(false);

  const refresh = useCallback(async () => {
    if (!GatewayNative) return;
    setState(await GatewayNative.getState());
    setMissing(await GatewayNative.missingPermissions());
    setBattery(GatewayNative.isIgnoringBatteryOptimizations());
    setLogs((await GatewayNative.getLogs()).slice(-40).reverse());
  }, []);

  useEffect(() => {
    // Load after the first render; the result arrives in a callback, not in the effect body.
    void Promise.resolve().then(refresh);
    if (!GatewayNative) return;
    const a = GatewayNative.addListener('onState', (s) => {
      setState(s);
      if (s.paired && s.connected) setQr(null);
    });
    const b = GatewayNative.addListener('onLog', ({ line }) => setLogs((l) => [line, ...l].slice(0, 40)));
    return () => {
      a.remove();
      b.remove();
    };
  }, [refresh]);

  const grant = async () => {
    await PermissionsAndroid.requestMultiple([...missing, 'android.permission.POST_NOTIFICATIONS'] as Permission[]);
    await refresh();
  };

  const status = !state?.running
    ? t.statusStopped
    : !state.bluetoothOn
      ? t.statusBluetoothOff
      : state.connected
        ? `${t.statusConnected} · ${t.via(state.linkKind ?? 'ble')}`
        : state.paired
          ? t.statusWaiting
          : t.statusUnpaired;

  return (
    <ScrollView style={{ backgroundColor: M.surface }} contentContainerStyle={styles.content}>
      <Stack.Screen options={{ title: t.appName, headerStyle: { backgroundColor: M.surface }, headerShadowVisible: false }} />

      <View style={[styles.hero, { backgroundColor: state?.connected ? M.tonal : M.card }]}>
        <View style={[styles.dot, { backgroundColor: state?.connected ? M.good : M.muted }]} />
        <Text style={styles.heroText}>{status}</Text>
      </View>

      <Text style={styles.section}>{t.setup}</Text>
      <Card title={t.permissions} body={t.permissionsBody}>
        <Button label={missing.length ? t.grant : t.granted} disabled={!missing.length} onPress={grant} />
      </Card>
      <Card title={t.battery} body={t.batteryBody}>
        <Button
          label={battery ? t.done : t.open}
          tonal
          onPress={() => GatewayNative?.openBatterySettings()}
        />
      </Card>
      <Card title={t.gateway} body={t.gatewayBody}>
        <Button
          label={state?.running ? t.stop : t.start}
          tonal={state?.running}
          disabled={missing.length > 0}
          onPress={async () => {
            if (state?.running) GatewayNative?.stop();
            else await GatewayNative?.start();
            setTimeout(refresh, 500);
          }}
        />
      </Card>

      <Text style={styles.section}>{t.pairing}</Text>
      <Card title={state?.paired ? t.paired : t.pairing} body={t.pairingBody}>
        {qr ? (
          <View style={styles.qrBox}>
            <Image source={{ uri: `data:image/png;base64,${qr.qrPng}` }} style={styles.qr} />
            <View style={styles.row}>
              <Button
                label={copied ? t.copied : t.copyLink}
                tonal
                onPress={async () => {
                  await Clipboard.setStringAsync(qr.uri);
                  setCopied(true);
                }}
              />
              <Button
                label={t.hideCode}
                tonal
                onPress={() => {
                  GatewayNative?.endPairing();
                  setQr(null);
                }}
              />
            </View>
          </View>
        ) : (
          <View style={styles.row}>
            <Button
              label={t.showCode}
              disabled={!state?.running}
              onPress={async () => {
                setCopied(false);
                setQr((await GatewayNative?.beginPairing()) ?? null);
              }}
            />
            {state?.paired ? <Button label={t.unpair} tonal onPress={() => GatewayNative?.unpair()} /> : null}
          </View>
        )}
      </Card>

      <Text style={styles.section}>{t.audio}</Text>
      <Card title={t.audio} body={t.audioBody} />

      <Text style={styles.section}>{t.logs}</Text>
      <View style={[styles.card, { gap: 4 }]}>
        {logs.length === 0 ? <Text style={styles.body}>{t.noLogs}</Text> : null}
        {logs.map((l, i) => (
          <Text key={`${i}-${l}`} style={styles.log} numberOfLines={1}>
            {l}
          </Text>
        ))}
      </View>
    </ScrollView>
  );
}

function Card({ title, body, children }: { title: string; body: string; children?: React.ReactNode }) {
  return (
    <View style={styles.card}>
      <Text style={styles.title}>{title}</Text>
      <Text style={styles.body}>{body}</Text>
      {children ? <View style={styles.actions}>{children}</View> : null}
    </View>
  );
}

function Button({ label, onPress, tonal, disabled }: { label: string; onPress?: () => void; tonal?: boolean; disabled?: boolean }) {
  return (
    <Pressable
      disabled={disabled}
      onPress={onPress}
      android_ripple={{ color: '#00000022', borderless: false }}
      style={[styles.button, { backgroundColor: tonal ? M.tonal : M.primary, opacity: disabled ? 0.45 : 1 }]}>
      <Text style={[styles.buttonText, { color: tonal ? M.onTonal : M.onPrimary }]}>{label}</Text>
    </Pressable>
  );
}

const styles = StyleSheet.create({
  content: { padding: 16, gap: 12, paddingBottom: 48 },
  hero: { flexDirection: 'row', alignItems: 'center', gap: 12, padding: 20, borderRadius: 28 },
  dot: { width: 12, height: 12, borderRadius: 6 },
  heroText: { fontSize: 20, fontWeight: '500', color: M.onSurface, flex: 1 },
  section: { fontSize: 14, fontWeight: '500', color: M.primary, marginTop: 12, marginHorizontal: 4 },
  card: { backgroundColor: M.card, borderRadius: 24, padding: 20, gap: 6 },
  title: { fontSize: 18, fontWeight: '500', color: M.onSurface },
  body: { fontSize: 14, lineHeight: 20, color: M.muted },
  actions: { marginTop: 10, flexDirection: 'row', gap: 8, flexWrap: 'wrap' },
  row: { flexDirection: 'row', gap: 8, flexWrap: 'wrap' },
  button: { borderRadius: 20, paddingHorizontal: 22, height: 40, justifyContent: 'center', overflow: 'hidden' },
  buttonText: { fontSize: 14, fontWeight: '500', letterSpacing: 0.1 },
  qrBox: { alignItems: 'center', gap: 12, marginTop: 4 },
  qr: { width: 260, height: 260, borderRadius: 12, backgroundColor: '#FFFFFF' },
  log: { fontSize: 12, color: M.muted, fontFamily: 'monospace' },
});
