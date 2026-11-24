import { Redirect } from 'expo-router';
import { Platform } from 'react-native';

/** The platform picks the role: iOS is the client, Android is the gateway. */
export default function Index() {
  return <Redirect href={Platform.OS === 'ios' ? '/calls' : '/gateway'} />;
}
