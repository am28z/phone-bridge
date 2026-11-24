import { Stack } from 'expo-router';
import { Text, View } from 'react-native';

import { useStrings } from '@/i18n';

export default function GatewayHome() {
  const t = useStrings();
  return (
    <View style={{ flex: 1, alignItems: 'center', justifyContent: 'center' }}>
      <Stack.Screen options={{ title: t.gateway.title }} />
      <Text>{t.gateway.title}</Text>
    </View>
  );
}
