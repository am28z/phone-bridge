import { Stack } from 'expo-router';

import { useStrings } from '@/i18n';

export default function Layout() {
  const t = useStrings();
  return (
    <Stack>
      <Stack.Screen name="index" options={{ title: t.tabs.messages, headerLargeTitle: true }} />
    </Stack>
  );
}
