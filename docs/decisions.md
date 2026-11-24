# Decisions and checks

A log of choices made during development and what was checked before each library was added.
Newest entries at the bottom.

## Platform targets

- iOS deployment target 26.0, because the only client device runs iOS 26 and the UI relies on
  iOS 26 APIs (Liquid Glass tab bar, tab bar accessory, toolbar menus).
- Android `minSdkVersion` 31 (Android 12), the oldest version the gateway supports. It is the
  first version with the `BLUETOOTH_ADVERTISE` and `BLUETOOTH_CONNECT` runtime permissions.
- Bundle ID and application ID: `io.github.am28z.phonebridge`, chosen by the owner.
- Expo SDK 58 (React Native 0.88.1). SDK 58 runs only on the New Architecture.

## Libraries

Every library below is an Expo SDK 58 package, versioned with the SDK by `npx expo install`.
For each one, the check was the same: the package ships with SDK 58, it builds as a native
module on the New Architecture (it compiled into the iOS 26 simulator build and the Android
build), and it uses only public iOS 26 and Android 12+ APIs.

| Package | Why | Notes |
|---|---|---|
| `expo-router` (`NativeTabs`, `Stack.Toolbar`, `Stack.SearchBar`) | Real `UITabBarController`, `UINavigationBar` large titles, toolbar menus and search. | `NativeTabs.BottomAccessory` uses the iOS 26 tab bar accessory. |
| `expo-glass-effect` | Liquid Glass on the conversation composer and header pill. | Renders `UIGlassEffect` on iOS 26. |
| `expo-symbols` | SF Symbols. | |
| `@expo/ui` (`swift-ui`) | The Settings sheet is a real SwiftUI `Form`. | |
| `expo-localization` | Language detection, RTL support, `CFBundleLocalizations` (en, fa). | |
| `expo-clipboard` | Copy a one-time code from a message. | |
| `expo-haptics` | Keypad and send feedback. | |
| `expo-camera` | Scan the pairing QR code. | Barcode scanning only; no microphone permission. |
| `expo-dev-client`, `expo-build-properties` | Local development builds, SDK levels, the local `BridgeProtocol` pod. | No EAS. |

Native dependencies outside npm:

- Android: `org.bouncycastle:bcprov-jdk18on` for X25519 (Android 12 lacks dependable XDH), and
  `com.google.zxing:core` to draw the pairing QR code.
- iOS: CryptoKit, CoreBluetooth, CallKit, Contacts, UserNotifications and Intents. All are system
  frameworks.

## React Native patches

- `patches/react-native-screens+4.30.1.patch`: the header no longer sets
  `largeTitleTextAttributes` from the theme color. Without this, every large title uses a fixed
  34 pt font and ignores Dynamic Type. Applied by `patch-package` on `npm install`.

## RTL large titles

In right-to-left layout, React Native's Fabric `ScrollView` applies `scaleX(-1)` to the scroll
view and flips its content back. iOS 26 draws the navigation bar's large title inside that
scroll view, so Persian large titles appeared mirrored and on the wrong side. `src/ui/rtl.ts`
keeps the scroll view left-to-right and lays out only its content right-to-left.

## Simulator testing

The iOS simulator has no Bluetooth, so development builds start in demo mode on the simulator.
For end-to-end tests, the gateway also listens on TCP `127.0.0.1:47800` in debug builds. With
`adb forward tcp:47800 tcp:47800`, the simulator client reaches an Android emulator or a phone
over the same framed, encrypted protocol.

## Checked on the simulator

- Dynamic Type: at the accessibility-large text size, lists and large titles scale with the
  system setting. The tab bar accessory caps its text at 1.25x because its height is fixed.
- Contacts write-back: three gateway contacts were added next to the six sample contacts, a
  second pairing added none, and **Remove Synced Contacts** removed only the three.
- SMS de-duplication: a message received live and later returned by a sync appears once.

## Open questions

- Communication Notifications (sender photo on SMS notifications) need the
  `com.apple.developer.usernotifications.communication` entitlement. It is unverified whether a
  free Personal Team can sign it. The app falls back to standard notifications without it.
- Call control through the companion `InCallService` needs the `MANAGE_ONGOING_CALLS` app-op.
  The fallback uses `TelecomManager.acceptRingingCall` and `endCall`.
- Background wake: once iOS terminates the app, the L2CAP channel closes and the gateway has
  no GATT event to wake it with. A pending `connect()` to the known peripheral should relaunch
  the app when the link comes back, but this needs a device test: lock the iPhone for 15
  minutes, then call the Note 10+.
- CallKit has not run yet (the simulator test would ring through the Mac speakers).
- The Android gateway keeps its static key in plain `SharedPreferences`. Move it to the
  Android Keystore before release.
