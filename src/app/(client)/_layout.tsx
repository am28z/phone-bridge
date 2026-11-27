import { router, usePathname } from 'expo-router';
import { NativeTabs } from 'expo-router/native-tabs';
import { useEffect, useRef } from 'react';
import { Alert, AppState } from 'react-native';

import { initClient, setDataSources } from '@/client/bridge';
import { getState, selectMissedCount, selectUnreadTotal, useClient } from '@/client/store';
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

  // iOS draws its call screen only on the lock screen. Whenever the app is in front with a
  // call that is not just ringing (answered, dialing, or opened from the green call pill),
  // show the in-app call screen.
  const callState = useClient((s) => s.activeCall?.state);
  const pathname = usePathname();
  const onCallScreen = useRef(false);
  useEffect(() => {
    onCallScreen.current = pathname === '/call';
  }, [pathname]);
  useEffect(() => {
    const present = () => {
      const call = getState().activeCall;
      if (!call || call.state === 'ringing' || onCallScreen.current) return;
      if (AppState.currentState !== 'active') return;
      onCallScreen.current = true;
      router.push('/call');
    };
    present();
    const sub = AppState.addEventListener('change', (s) => s === 'active' && present());
    return () => sub.remove();
  }, [callState]);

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
