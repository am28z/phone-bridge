import {
  Button,
  Form,
  Host,
  LabeledContent,
  Section,
  Text,
  Toggle,
} from '@expo/ui/swift-ui';
import { router, Stack } from 'expo-router';
import { Alert, useColorScheme } from 'react-native';

import { bridge, startDemo, stopDemo } from '@/client/bridge';
import { setState, useClient } from '@/client/store';
import { useLanguage, useStrings } from '@/i18n';
import { formatNumber } from '@/i18n/format';

import { ClientNative } from '../../modules/phone-bridge';

/** Settings sheet, built from real SwiftUI Form controls. */
export default function SettingsScreen() {
  const t = useStrings();
  const lang = useLanguage();
  const scheme = useColorScheme();
  const { connection, gateway, demo, prefs } = useClient((s) => s);
  const sim = gateway?.sims[0];
  const setPref = (key: keyof typeof prefs, value: boolean) => {
    setState((s) => ({ prefs: { ...s.prefs, [key]: value } }));
    const nativeKey = { leftBehindAlert: 'leftBehind', lowBatteryAlert: 'lowBattery', syncContacts: 'syncContacts', messageSound: 'smsSoundOff' }[key];
    ClientNative?.setPref(nativeKey, key === 'messageSound' ? !value : value);
  };

  return (
    <>
      <Stack.Toolbar placement="right">
        <Stack.Toolbar.Button variant="done" icon="checkmark" onPress={() => router.back()} />
      </Stack.Toolbar>
      <Host style={{ flex: 1 }} colorScheme={scheme === 'dark' ? 'dark' : 'light'} layoutDirection={lang === 'fa' ? 'rightToLeft' : 'leftToRight'}>
        <Form>
          {gateway ? (
            <Section title={t.settings.gateway}>
              <LabeledContent label={t.settings.device}>
                <Text>{gateway.deviceName}</Text>
              </LabeledContent>
              <LabeledContent label={t.settings.status}>
                <Text>{demo ? `${t.status[connection]} · ${t.status.demo}` : t.status[connection]}</Text>
              </LabeledContent>
              <LabeledContent label={t.settings.battery}>
                <Text>{`${formatNumber(gateway.batteryPercent, lang)}%${gateway.charging ? ` · ${t.status.charging}` : ''}`}</Text>
              </LabeledContent>
              {sim ? (
                <LabeledContent label={t.settings.carrier}>
                  <Text>{`${sim.carrierName} · ${sim.networkType}`}</Text>
                </LabeledContent>
              ) : null}
            </Section>
          ) : null}
          {gateway ? (
            <Section title={t.settings.controls} footer={<Text>{t.settings.hotspotFooter}</Text>}>
              <Toggle
                label={t.settings.hotspot}
                systemImage="personalhotspot"
                isOn={gateway.hotspotEnabled}
                onIsOnChange={(on) => bridge.setHotspot(on)}
              />
              <Button label={t.settings.ring} systemImage="speaker.wave.3" onPress={() => bridge.ringGateway(true)} />
            </Section>
          ) : null}
          <Section title={t.settings.alerts} footer={<Text>{t.settings.leftBehindFooter}</Text>}>
            <Toggle
              label={t.settings.leftBehind}
              systemImage="bell.badge"
              isOn={prefs.leftBehindAlert}
              onIsOnChange={(on) => setPref('leftBehindAlert', on)}
            />
            <Toggle
              label={t.settings.lowBattery}
              systemImage="battery.25percent"
              isOn={prefs.lowBatteryAlert}
              onIsOnChange={(on) => setPref('lowBatteryAlert', on)}
            />
          </Section>
          <Section title={t.settings.sounds} footer={<Text>{t.settings.soundsFooter}</Text>}>
            <LabeledContent label={t.settings.ringtone}>
              <Text>{t.settings.ringtoneDefault}</Text>
            </LabeledContent>
            <Toggle
              label={t.settings.messageSound}
              systemImage="speaker.wave.2"
              isOn={prefs.messageSound}
              onIsOnChange={(on) => setPref('messageSound', on)}
            />
          </Section>
          <Section title={t.settings.contacts} footer={<Text>{t.settings.contactsFooter}</Text>}>
            <Toggle
              label={t.settings.syncContacts}
              systemImage="person.2"
              isOn={prefs.syncContacts}
              onIsOnChange={(on) => setPref('syncContacts', on)}
            />
            <Button
              label={t.settings.removeContacts}
              role="destructive"
              onPress={() => void ClientNative?.removeSyncedContacts()}
            />
          </Section>
          <Section title={t.settings.pairing} footer={<Text>{t.settings.backgroundFooter}</Text>}>
            {connection === 'unpaired' ? (
              <Button label={t.settings.pair} systemImage="qrcode.viewfinder" onPress={() => router.push('/pair')} />
            ) : null}
            {demo ? (
              <Button label={t.settings.exitDemo} onPress={() => stopDemo()} />
            ) : connection === 'unpaired' ? (
              <Button label={t.settings.tryDemo} onPress={() => startDemo(lang)} />
            ) : (
              <Button
                label={t.settings.unpair}
                role="destructive"
                onPress={() =>
                  Alert.alert(t.settings.unpair, undefined, [
                    { text: t.common.cancel, style: 'cancel' },
                    { text: t.settings.unpair, style: 'destructive', onPress: () => ClientNative?.unpair() },
                  ])
                }
              />
            )}
          </Section>
          {__DEV__ ? (
            <Section title="Developer">
              <Button
                label="Use test gateway over USB (127.0.0.1:47800)"
                systemImage="cable.connector"
                onPress={() => {
                  if (demo) stopDemo();
                  ClientNative?.setDevHost('127.0.0.1');
                }}
              />
              <Button label="Use Bluetooth" systemImage="antenna.radiowaves.left.and.right" onPress={() => ClientNative?.setDevHost(null)} />
            </Section>
          ) : null}
        </Form>
      </Host>
    </>
  );
}
