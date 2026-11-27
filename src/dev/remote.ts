import { router } from 'expo-router';
import { Dimensions, Keyboard } from 'react-native';

import { getState, setState } from '@/client/store';

/**
 * Development only: lets a JavaScript debugger drive the app during UI review, for example
 * `__pb.go('/settings')` or `__pb.set({ activeCall: null })`. The root layout loads this file
 * only when `__DEV__` is true, so release builds do not contain it.
 */
(globalThis as { __pb?: unknown }).__pb = {
  go: (path: string) => router.push(path as never),
  replace: (path: string) => router.replace(path as never),
  back: () => router.back(),
  dismissAll: () => router.dismissAll(),
  get: getState,
  set: setState,
  keyboard: () => ({ metrics: Keyboard.metrics(), window: Dimensions.get('window'), screen: Dimensions.get('screen') }),
};
