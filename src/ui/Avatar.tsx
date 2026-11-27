import { SymbolView } from 'expo-symbols';
import { Text, useColorScheme, View } from 'react-native';

interface Props {
  name?: string | null;
  size?: number;
}

/**
 * Contact monogram with the default avatar gradient of iOS 27 (measured in Contacts and
 * Messages: light #B5CDE6 to #8895C6, dark #69667A to #40375C). Unknown senders get the
 * person glyph.
 */
export function Avatar({ name, size = 40 }: Props) {
  const dark = useColorScheme() === 'dark';
  const gradient = dark
    ? 'linear-gradient(180deg, #69667A 0%, #40375C 100%)'
    : 'linear-gradient(180deg, #B5CDE6 0%, #8895C6 100%)';
  const initials = name ? monogram(name) : null;
  return (
    <View
      style={{
        width: size,
        height: size,
        borderRadius: size / 2,
        alignItems: 'center',
        justifyContent: 'center',
        overflow: 'hidden',
        experimental_backgroundImage: gradient,
      }}>
      {initials ? (
        <Text
          allowFontScaling={false}
          style={{ color: '#FFFFFF', fontSize: size * 0.42, fontWeight: '600', fontFamily: 'ui-rounded' }}>
          {initials}
        </Text>
      ) : (
        <SymbolView
          name="person.fill"
          tintColor="#FFFFFF"
          size={size * 0.6}
          style={{ width: size * 0.6, height: size * 0.6, marginTop: size * 0.22 }}
        />
      )}
    </View>
  );
}

export function monogram(name: string): string | null {
  const words = name.trim().split(/\s+/).filter((w) => /\p{L}/u.test(w));
  if (words.length === 0) return null;
  const first = [...words[0]][0] ?? '';
  const last = words.length > 1 ? ([...words[words.length - 1]][0] ?? '') : '';
  // Persian/Arabic letters change shape when joined, so show a single letter for them.
  if (/[؀-ۿ]/.test(first)) return first;
  return (first + last).toUpperCase();
}
