import { GlassView } from 'expo-glass-effect';
import { SymbolView } from 'expo-symbols';
import { useState } from 'react';
import { I18nManager, Pressable, StyleSheet, TextInput, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';

import { useStrings } from '@/i18n';

import { C } from './colors';
import { useKeyboardVisible } from './keyboard';

interface Props {
  /** Called with the trimmed text. Return false to keep the text in the field. */
  onSend: (text: string) => boolean | void;
  autoFocus?: boolean;
}

/**
 * The message field of iOS 27 Messages: a glass capsule 44 points tall, 16 points from each
 * edge, with the green SMS send button inside it once there is text. The "+" and audio
 * buttons of Messages are left out on purpose: the gateway sends plain SMS only, so they
 * would do nothing.
 */
export function Composer({ onSend, autoFocus }: Props) {
  const t = useStrings();
  const insets = useSafeAreaInsets();
  const keyboardVisible = useKeyboardVisible();
  const [text, setText] = useState('');
  const canSend = text.trim().length > 0;
  const send = () => {
    if (!canSend) return;
    if (onSend(text.trim()) !== false) setText('');
  };
  return (
    <View style={[styles.composer, { paddingBottom: keyboardVisible ? 18 : Math.max(insets.bottom, 8) }]}>
      <GlassView style={styles.field}>
        <TextInput
          style={styles.input}
          value={text}
          onChangeText={setText}
          placeholder={t.messages.inputPlaceholder}
          placeholderTextColor={C.tertiaryLabel}
          autoFocus={autoFocus}
          multiline
        />
        {canSend ? (
          <Pressable onPress={send} accessibilityRole="button" accessibilityLabel={t.messages.send} hitSlop={8} style={styles.send}>
            <SymbolView name="arrow.up.circle.fill" size={32} tintColor={C.green} />
          </Pressable>
        ) : null}
      </GlassView>
    </View>
  );
}

const styles = StyleSheet.create({
  composer: { flexDirection: 'row', alignItems: 'flex-end', paddingHorizontal: 16, paddingTop: 6 },
  field: {
    flex: 1,
    flexDirection: 'row',
    alignItems: 'flex-end',
    minHeight: 44,
    borderRadius: 22,
    paddingStart: 16,
    paddingEnd: 6,
  },
  // A text input does not swap "left" in right-to-left layouts the way Text does.
  input: {
    flex: 1,
    fontSize: 17,
    lineHeight: 22,
    color: C.label,
    paddingTop: 11,
    paddingBottom: 11,
    maxHeight: 140,
    textAlign: I18nManager.isRTL ? 'right' : 'left',
  },
  send: { marginBottom: 6 },
});
