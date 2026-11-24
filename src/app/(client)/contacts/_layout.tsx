import { Stack } from 'expo-router';

import { useStrings } from '@/i18n';
import { C } from '@/ui/colors';

export default function Layout() {
  const t = useStrings();
  return (
    <Stack screenOptions={{ contentStyle: { backgroundColor: C.background } }}>
      <Stack.Screen name="index" options={{ title: t.tabs.contacts, headerLargeTitle: true }} />
    </Stack>
  );
}
