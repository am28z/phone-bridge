import { Stack } from 'expo-router';

import { C } from '@/ui/colors';

export default function Layout() {
  return (
    <Stack screenOptions={{ contentStyle: { backgroundColor: C.background } }}>
      <Stack.Screen name="index" options={{ headerShown: false }} />
    </Stack>
  );
}
