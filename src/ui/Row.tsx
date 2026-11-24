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

/** Hairline separator inset from the leading edge, like UITableView. */
export function Separator({ inset = 0 }: { inset?: number }) {
  return <View style={[styles.separator, { marginStart: inset }]} />;
}

const styles = StyleSheet.create({
  row: { flexDirection: 'row', alignItems: 'center' },
  separator: { height: StyleSheet.hairlineWidth, backgroundColor: C.separator },
});
