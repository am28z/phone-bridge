import { NativeTabs } from 'expo-router/native-tabs';
import { useEffect, useRef } from 'react';
import { Alert } from 'react-native';

import { initClient, setDataSources } from '@/client/bridge';
import { selectMissedCount, selectUnreadTotal, useClient } from '@/client/store';
import { useLanguage, useStrings } from '@/i18n';
import { formatNumber } from '@/i18n/format';
import { GatewayAccessory } from '@/ui/GatewayAccessory';

export default function ClientTabs() {
  const t = useStrings();
  const lang = useLanguage();
  const unread = useClient(selectUnreadTotal);
  const missed = useClient(selectMissedCount);

  useEffect(() => {
    void initClient(lang);
  }, [lang]);

  // First connection after pairing: ask where Phone Bridge takes its data from. Nothing is
  // synced until the user answers; "Not Now" asks again on the next connection.
  const connection = useClient((s) => s.connection);
  const needsChoice = useClient((s) => !s.demo && s.data != null && !s.data.chosen);
  const asked = useRef(false);
  useEffect(() => {
    if (connection !== 'connected') {
      asked.current = false;
      return;
    }
    if (!needsChoice || asked.current) return;
    asked.current = true;
    Alert.alert(t.settings.chooseTitle, t.settings.chooseMessage, [
      { text: t.settings.chooseAndroid, onPress: () => setDataSources('android', true, true) },
      { text: t.settings.chooseIphone, onPress: () => setDataSources('iphone', false, false) },
      { text: t.settings.chooseBoth, onPress: () => setDataSources('both', true, true), isPreferred: true },
      { text: t.settings.chooseLater, style: 'cancel' },
    ]);
  }, [connection, needsChoice, t]);

  return (
    <NativeTabs minimizeBehavior="onScrollDown">
      <NativeTabs.BottomAccessory>
        <GatewayAccessory />
      </NativeTabs.BottomAccessory>
      <NativeTabs.Trigger name="calls">
        <NativeTabs.Trigger.Label>{t.tabs.calls}</NativeTabs.Trigger.Label>
        <NativeTabs.Trigger.Icon sf={{ default: 'phone', selected: 'phone.fill' }} />
        {missed > 0 ? <NativeTabs.Trigger.Badge>{formatNumber(missed, lang)}</NativeTabs.Trigger.Badge> : null}
      </NativeTabs.Trigger>
      <NativeTabs.Trigger name="messages">
        <NativeTabs.Trigger.Label>{t.tabs.messages}</NativeTabs.Trigger.Label>
        <NativeTabs.Trigger.Icon sf={{ default: 'message', selected: 'message.fill' }} />
        {unread > 0 ? <NativeTabs.Trigger.Badge>{formatNumber(unread, lang)}</NativeTabs.Trigger.Badge> : null}
      </NativeTabs.Trigger>
      <NativeTabs.Trigger name="contacts">
        <NativeTabs.Trigger.Label>{t.tabs.contacts}</NativeTabs.Trigger.Label>
        <NativeTabs.Trigger.Icon sf={{ default: 'person.crop.circle', selected: 'person.crop.circle.fill' }} />
      </NativeTabs.Trigger>
      <NativeTabs.Trigger name="keypad">
        <NativeTabs.Trigger.Label>{t.tabs.keypad}</NativeTabs.Trigger.Label>
        <NativeTabs.Trigger.Icon sf={{ default: 'circle.grid.3x3', selected: 'circle.grid.3x3.fill' }} />
      </NativeTabs.Trigger>
    </NativeTabs>
  );
}
