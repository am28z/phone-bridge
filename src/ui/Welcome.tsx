import { router } from 'expo-router';
import { SymbolView } from 'expo-symbols';
import { Pressable, ScrollView, StyleSheet, Text, View } from 'react-native';

import { startDemo } from '@/client/bridge';
import { useLanguage, useStrings } from '@/i18n';

import { C } from './colors';
import { largeTitleListProps } from './rtl';

/** First-run screen shown in place of the tabs' content until a gateway is paired. */
export function Welcome() {
  const t = useStrings();
  const lang = useLanguage();
  const steps = [t.welcome.step1, t.welcome.step2, t.welcome.step3];
  return (
    <ScrollView
      contentInsetAdjustmentBehavior="automatic"
      style={largeTitleListProps().style}
      contentContainerStyle={[styles.container, largeTitleListProps().contentContainerStyle]}>
      <View style={styles.icon}>
        <SymbolView name="iphone.radiowaves.left.and.right" size={44} tintColor={C.green} />
      </View>
      <Text style={styles.title}>{t.welcome.title}</Text>
      <Text style={styles.body}>{t.welcome.body}</Text>
      <View style={styles.steps}>
        {steps.map((step, i) => (
          <View key={step} style={styles.step}>
            <View style={styles.badge}>
              <Text style={styles.badgeText}>{(i + 1).toLocaleString(lang === 'fa' ? 'fa-IR' : 'en-US')}</Text>
            </View>
            <Text style={styles.stepText}>{step}</Text>
          </View>
        ))}
      </View>
      <Pressable onPress={() => router.push('/pair')} style={({ pressed }) => [styles.primary, pressed && { opacity: 0.8 }]}>
        <Text style={styles.primaryText}>{t.welcome.pair}</Text>
      </Pressable>
      <Pressable onPress={() => startDemo(lang)} hitSlop={8}>
        <Text style={styles.secondary}>{t.welcome.demo}</Text>
      </Pressable>
      <Text style={styles.note}>{t.welcome.keepOpen}</Text>
    </ScrollView>
  );
}

const styles = StyleSheet.create({
  container: { padding: 28, paddingTop: 12, alignItems: 'center', gap: 14, paddingBottom: 160 },
  icon: { width: 88, height: 88, borderRadius: 22, backgroundColor: C.secondaryBackground, alignItems: 'center', justifyContent: 'center', marginTop: 12 },
  title: { fontSize: 28, fontWeight: '700', color: C.label, textAlign: 'center' },
  body: { fontSize: 17, lineHeight: 23, color: C.secondaryLabel, textAlign: 'center' },
  steps: { alignSelf: 'stretch', gap: 14, marginVertical: 10 },
  step: { flexDirection: 'row', alignItems: 'center', gap: 14 },
  badge: { width: 30, height: 30, borderRadius: 15, backgroundColor: C.blue, alignItems: 'center', justifyContent: 'center' },
  badgeText: { color: '#FFFFFF', fontWeight: '700', fontSize: 15 },
  stepText: { flex: 1, fontSize: 16, lineHeight: 21, color: C.label, textAlign: 'left' },
  primary: { alignSelf: 'stretch', backgroundColor: C.blue, borderRadius: 14, paddingVertical: 15, alignItems: 'center', marginTop: 6 },
  primaryText: { color: '#FFFFFF', fontSize: 17, fontWeight: '600' },
  secondary: { color: C.blue, fontSize: 17, paddingVertical: 6 },
  note: { fontSize: 13, lineHeight: 18, color: C.secondaryLabel, textAlign: 'center', marginTop: 8 },
});
