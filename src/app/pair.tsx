import { CameraView, useCameraPermissions } from 'expo-camera';
import * as Clipboard from 'expo-clipboard';
import * as Haptics from 'expo-haptics';
import { router, useLocalSearchParams } from 'expo-router';
import { useEffect, useRef, useState } from 'react';
import { Alert, Linking, Pressable, StyleSheet, Text, View } from 'react-native';

import { stopDemo } from '@/client/bridge';
import { getState } from '@/client/store';
import { useStrings } from '@/i18n';
import { C } from '@/ui/colors';

import { ClientNative } from '../../modules/phone-bridge';

const PREFIX = 'phonebridge://pair?';

/** Percent-encodes a gateway name the way PROTOCOL.md requires (unreserved: A-Z a-z 0-9 - . _ ~). */
function encodeName(name: string): string {
  return encodeURIComponent(name).replace(/[!'()*]/g, (c) => `%${c.charCodeAt(0).toString(16).toUpperCase()}`);
}

/** Scans the QR code the Android gateway shows, or accepts a pasted pairing link. */
export default function PairScreen() {
  const t = useStrings();
  const [permission, requestPermission] = useCameraPermissions();
  const [busy, setBusy] = useState(false);
  const handled = useRef(false);
  // The QR code holds a phonebridge://pair link, so the iPhone Camera app can open it here too.
  // Expo Router passes the link's query as route params.
  const params = useLocalSearchParams<{ v?: string; id?: string; n?: string; k?: string; s?: string }>();
  const openedWith =
    params.id && params.k && params.s
      ? `${PREFIX}v=${params.v ?? '1'}&id=${params.id}&n=${encodeName(params.n ?? '')}&k=${params.k}&s=${params.s}`
      : null;

  useEffect(() => {
    if (permission && !permission.granted && permission.canAskAgain) void requestPermission();
  }, [permission, requestPermission]);

  const pair = async (uri: string) => {
    if (handled.current) return;
    if (!uri.startsWith(PREFIX)) {
      Alert.alert(t.pair.invalid);
      return;
    }
    handled.current = true;
    setBusy(true);
    try {
      if (getState().demo) stopDemo();
      await ClientNative?.requestPermissions();
      await ClientNative?.pair(uri);
      Haptics.notificationAsync(Haptics.NotificationFeedbackType.Success);
      router.dismissAll();
    } catch (e) {
      handled.current = false;
      setBusy(false);
      Alert.alert(t.pair.invalid, String(e));
    }
  };

  useEffect(() => {
    if (openedWith?.startsWith(PREFIX)) queueMicrotask(() => void pair(openedWith));
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [openedWith]);

  return (
    <View style={styles.container}>
      {permission?.granted ? (
        <CameraView
          style={styles.camera}
          facing="back"
          barcodeScannerSettings={{ barcodeTypes: ['qr'] }}
          onBarcodeScanned={({ data }) => void pair(data)}
        />
      ) : (
        <View style={[styles.camera, styles.denied]}>
          <Text style={styles.deniedText}>{t.pair.cameraDenied}</Text>
          <Pressable onPress={() => Linking.openSettings()}>
            <Text style={styles.link}>{t.pair.openSettings}</Text>
          </Pressable>
        </View>
      )}
      <Text style={styles.instructions}>{busy ? t.pair.pairing : t.pair.instructions}</Text>
      <Pressable
        disabled={busy}
        onPress={async () => pair((await Clipboard.getStringAsync()).trim())}
        style={({ pressed }) => [styles.pasteButton, pressed && { opacity: 0.6 }]}>
        <Text style={styles.pasteText}>{t.pair.paste}</Text>
      </Pressable>
      <Text style={styles.hint}>{t.pair.pasteHint}</Text>
    </View>
  );
}

const styles = StyleSheet.create({
  container: { flex: 1, backgroundColor: C.groupedBackground, padding: 20, gap: 16 },
  camera: { width: '100%', aspectRatio: 1, borderRadius: 24, overflow: 'hidden', marginTop: 8 },
  denied: { alignItems: 'center', justifyContent: 'center', backgroundColor: C.secondaryBackground, gap: 12, padding: 24 },
  deniedText: { color: C.secondaryLabel, fontSize: 15, textAlign: 'center' },
  link: { color: C.blue, fontSize: 17 },
  instructions: { color: C.label, fontSize: 17, textAlign: 'center', lineHeight: 23 },
  pasteButton: { alignSelf: 'center', paddingHorizontal: 20, paddingVertical: 12, borderRadius: 22, backgroundColor: C.secondaryBackground },
  pasteText: { color: C.blue, fontSize: 17, fontWeight: '600' },
  hint: { color: C.secondaryLabel, fontSize: 13, textAlign: 'center' },
});
