import { DarkTheme, DefaultTheme, Stack, ThemeProvider } from 'expo-router';
import { useColorScheme } from 'react-native';

import { useStrings } from '@/i18n';
import { C } from '@/ui/colors';

if (__DEV__) {
  // eslint-disable-next-line @typescript-eslint/no-require-imports
  require('@/dev/remote');
}

export default function RootLayout() {
  const scheme = useColorScheme();
  const t = useStrings();
  return (
    <ThemeProvider value={scheme === 'dark' ? DarkTheme : DefaultTheme}>
      <Stack screenOptions={{ headerShown: false }}>
        <Stack.Screen
          name="settings"
          options={{ presentation: 'modal', headerShown: true, title: t.settings.title }}
        />
        <Stack.Screen
          name="conversation/[threadId]"
          options={{
            headerShown: true,
            headerTransparent: true,
            headerTitle: '',
            headerBackButtonDisplayMode: 'minimal',
            contentStyle: { backgroundColor: C.background },
          }}
        />
        <Stack.Screen
          name="compose"
          options={{ presentation: 'modal', headerShown: true, title: t.messages.newMessage }}
        />
        <Stack.Screen name="contact" options={{ presentation: 'modal' }} />
        <Stack.Screen
          name="call"
          options={{ presentation: 'fullScreenModal', gestureEnabled: false, animation: 'fade' }}
        />
        <Stack.Screen
          name="pair"
          options={{ presentation: 'modal', headerShown: true, title: t.settings.pair }}
        />
      </Stack>
    </ThemeProvider>
  );
}
