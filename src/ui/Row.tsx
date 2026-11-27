import type { ReactNode } from 'react';
import { Pressable, StyleSheet, View, type ViewStyle } from 'react-native';

import { C } from './colors';

interface Props {
  children: ReactNode;
  onPress?: () => void;
  onLongPress?: () => void;
  style?: ViewStyle;
}

/** A table-cell press target with the iOS gray selection highlight. */
export function Row({ children, onPress, onLongPress, style }: Props) {
  return (
    <Pressable
      onPress={onPress}
      onLongPress={onLongPress}
      style={({ pressed }) => [styles.row, style, pressed && { backgroundColor: C.fill }]}>
      {children}
    </Pressable>
  );
}

/**
 * List separator as in iOS 27: one point thick, inset from the leading edge by `inset` and
 * from the trailing edge by `trailing` (system lists stop 16 points before the edge).
 */
export function Separator({ inset = 0, trailing = 0 }: { inset?: number; trailing?: number }) {
  return <View style={[styles.separator, { marginStart: inset, marginEnd: trailing }]} />;
}

const styles = StyleSheet.create({
  row: { flexDirection: 'row', alignItems: 'center' },
  separator: { height: 1, backgroundColor: C.listSeparator },
});
