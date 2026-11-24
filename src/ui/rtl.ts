import { I18nManager, type ViewStyle } from 'react-native';

/**
 * In RTL, React Native's Fabric mirrors a ScrollView with scaleX(-1) and un-mirrors its content.
 * iOS 26 draws the navigation bar's large title inside the scroll view, so the title gets
 * mirrored too. Keep the scroll view itself LTR and lay out only the content RTL.
 */
export function largeTitleListProps(): { style?: ViewStyle; contentContainerStyle?: ViewStyle } {
  if (!I18nManager.isRTL) return {};
  return { style: { direction: 'ltr' }, contentContainerStyle: { direction: 'rtl' } };
}
