import { NativeTabs } from 'expo-router/native-tabs';

import { useStrings } from '@/i18n';

export default function ClientTabs() {
  const t = useStrings();
  return (
    <NativeTabs>
      <NativeTabs.Trigger name="calls">
        <NativeTabs.Trigger.Label>{t.tabs.calls}</NativeTabs.Trigger.Label>
        <NativeTabs.Trigger.Icon sf={{ default: 'phone', selected: 'phone.fill' }} />
      </NativeTabs.Trigger>
      <NativeTabs.Trigger name="messages">
        <NativeTabs.Trigger.Label>{t.tabs.messages}</NativeTabs.Trigger.Label>
        <NativeTabs.Trigger.Icon sf={{ default: 'message', selected: 'message.fill' }} />
      </NativeTabs.Trigger>
      <NativeTabs.Trigger name="contacts">
        <NativeTabs.Trigger.Label>{t.tabs.contacts}</NativeTabs.Trigger.Label>
        <NativeTabs.Trigger.Icon
          sf={{ default: 'person.crop.circle', selected: 'person.crop.circle.fill' }}
        />
      </NativeTabs.Trigger>
      <NativeTabs.Trigger name="keypad">
        <NativeTabs.Trigger.Label>{t.tabs.keypad}</NativeTabs.Trigger.Label>
        <NativeTabs.Trigger.Icon sf={{ default: 'circle.grid.3x3', selected: 'circle.grid.3x3.fill' }} />
      </NativeTabs.Trigger>
    </NativeTabs>
  );
}
