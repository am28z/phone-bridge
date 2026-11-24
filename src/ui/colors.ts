import { PlatformColor, type ColorValue } from 'react-native';

/** iOS semantic colors. They follow light/dark mode and Increase Contrast automatically. */
export const C = {
  label: PlatformColor('label'),
  secondaryLabel: PlatformColor('secondaryLabel'),
  tertiaryLabel: PlatformColor('tertiaryLabel'),
  separator: PlatformColor('separator'),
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
