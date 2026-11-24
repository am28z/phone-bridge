import { NativeTabs } from 'expo-router/native-tabs';
import { useEffect } from 'react';

import { connectNative, shouldAutoDemo, startDemo } from '@/client/bridge';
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
    connectNative();
    if (shouldAutoDemo && getState().connection === 'unpaired') startDemo(lang);
  }, [lang]);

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
