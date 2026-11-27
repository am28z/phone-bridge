import { DynamicColorIOS, Platform, PlatformColor, type ColorValue } from 'react-native';

/** iOS semantic colors. They follow light/dark mode and Increase Contrast automatically. */
export const C = {
  label: PlatformColor('label'),
  secondaryLabel: PlatformColor('secondaryLabel'),
  tertiaryLabel: PlatformColor('tertiaryLabel'),
  separator: PlatformColor('separator'),
  /**
   * List separators as iOS 27 draws them in Messages and Contacts: one point thick, lighter
   * than `separator` (measured #EDEDED on white and #38383A on black).
   */
  listSeparator: (Platform.OS === 'ios'
    ? DynamicColorIOS({ light: '#EDEDED', dark: '#38383A' })
    : '#EDEDED') as ColorValue,
  background: PlatformColor('systemBackground'),
  secondaryBackground: PlatformColor('secondarySystemBackground'),
  groupedBackground: PlatformColor('systemGroupedBackground'),
  fill: PlatformColor('systemGray5'),
  fillStrong: PlatformColor('systemGray4'),
  blue: PlatformColor('systemBlue'),
  green: PlatformColor('systemGreen'),
  red: PlatformColor('systemRed'),
  gray: PlatformColor('systemGray'),
  white: '#FFFFFF' as ColorValue,
};
