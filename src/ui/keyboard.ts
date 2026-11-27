import { useEffect, useState } from 'react';
import { Dimensions, Keyboard, LayoutAnimation, type KeyboardEvent } from 'react-native';

/** True while the keyboard is on screen (or on its way in). */
export function useKeyboardVisible(): boolean {
  const [visible, setVisible] = useState(() => Keyboard.isVisible());
  useEffect(() => {
    const show = Keyboard.addListener('keyboardWillShow', () => setVisible(true));
    const hide = Keyboard.addListener('keyboardWillHide', () => setVisible(false));
    return () => {
      show.remove();
      hide.remove();
    };
  }, []);
  return visible;
}

/**
 * How many points the keyboard covers at the bottom of the screen, animated with the
 * keyboard's own curve. Use it as bottom padding on a view that reaches the bottom of the
 * screen. `KeyboardAvoidingView` and `measureInWindow` both come out short inside a page
 * sheet on iOS 26 and later, because the sheet does not start at the top of the screen.
 */
export function useKeyboardHeight(): number {
  const [height, setHeight] = useState(() => covered(Keyboard.metrics()?.screenY));
  useEffect(() => {
    const animate = (e: KeyboardEvent) => {
      LayoutAnimation.configureNext({
        duration: Math.max(e.duration, 10),
        update: { type: LayoutAnimation.Types.keyboard },
      });
    };
    const change = Keyboard.addListener('keyboardWillChangeFrame', (e) => {
      animate(e);
      setHeight(covered(e.endCoordinates.screenY));
    });
    // No frame-change event follows when another field already had the keyboard up.
    const shown = Keyboard.addListener('keyboardDidShow', (e) => setHeight(covered(e.endCoordinates.screenY)));
    const hide = Keyboard.addListener('keyboardWillHide', (e) => {
      animate(e);
      setHeight(0);
    });
    return () => {
      change.remove();
      shown.remove();
      hide.remove();
    };
  }, []);
  return height;
}

function covered(keyboardTop: number | undefined): number {
  if (keyboardTop == null) return 0;
  return Math.max(0, Dimensions.get('screen').height - keyboardTop);
}
