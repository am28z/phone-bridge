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

## Matching iOS 27

The reference is the system apps on the iOS 27.0 simulator (the newest runtime Xcode has;
the owner's iPhone runs 27.2). It has Messages, Contacts and Settings, but no Phone app, so
the call list, keypad and in-call screen still follow iOS 26 until the owner sends
screenshots. iOS has no Persian localization: the right-to-left reference is the Arabic one.

The reference screenshots (`system-*.png`) and the app's own screens next to them
(`app-*.png`) are in `docs/reference/ios27/`.

Measured on the reference and applied in the app:

- List separators are 1 point thick and stop 16 points before the trailing edge. Their
  colour is #EDEDED on white and #38383A on black (`C.listSeparator`).
- The default avatar is a vertical gradient, #B5CDE6 to #8895C6 in light mode and #69667A to
  #40375C in dark mode.
- Messages rows are 93 points tall whatever the preview length, with a 45-point avatar.
- Contacts rows are 65 points tall with a 45-point avatar and a semibold name. Section
  headers are 40 points tall with an underline. The A to Z strip sits on the trailing edge.
- New Message is a page sheet: the close button on the trailing side, the "To:" capsule,
  the service caption, and the message field 18 points above the keyboard.
- `KeyboardAvoidingView` comes out short inside a page sheet on iOS 27, because the sheet
  does not start at the top of the screen. `useKeyboardHeight` pads by the keyboard height.

The contact card (`src/app/contact.tsx`) is a replica of the iOS 27 card, not
`CNContactViewController`. The system card always shows its own call and message buttons,
also with `allowsActions = false`, and they use the iPhone's cellular line and the Messages
app. The replica sends both through the gateway. Saving a contact uses the system "New
Contact" editor.

The "+" and audio buttons of the Messages field are left out: the gateway sends plain SMS,
so they would do nothing.

To drive the app on a simulator without touching it, development builds expose `__pb`
(`src/dev/remote.ts`) to a JavaScript debugger: `__pb.go('/settings')` opens a screen and
`__pb.set({...})` changes the store.

## Checked on the simulator

- Dynamic Type: at the accessibility-large text size, lists and large titles scale with the
  system setting. The tab bar accessory caps its text at 1.25x because its height is fixed.
- Contacts write-back: three gateway contacts were added next to the six sample contacts, a
  second pairing added none, and **Remove Synced Contacts** removed only the three.
- SMS de-duplication: a message received live and later returned by a sync appears once.

## Decisions from the first device tests (2026-11-27)

- CallKit needs the `voip` background mode. Without it iOS refuses every CallKit request as
  unentitled. The mode needs no paid capability and no PushKit.
- The gateway wakes the iPhone with a GATT notification. iOS does not wake a suspended app
  for L2CAP data.
- iOS shows its call screen for CallKit apps only on the lock screen, so the app has its own
  in-call screen and opens it when a call is answered or dialed.
- Saving Android contacts into the iPhone's Contacts is off by default. The user chooses
  where Phone Bridge takes its data from: the Android phone, this iPhone, or both.
- Call audio runs on a second L2CAP channel with its own keys (see `PROTOCOL.md`). The
  gateway captures the downlink in a helper process that runs as `shell`, because only
  `shell` holds `CAPTURE_AUDIO_OUTPUT`. The helper and the app authenticate each other with
  a per-install token over loopback TCP.

## Open questions

- Communication Notifications (sender photo on SMS notifications) need the
  `com.apple.developer.usernotifications.communication` entitlement. It is unverified whether a
  free Personal Team can sign it. The app falls back to standard notifications without it.
- Call control through the companion `InCallService` needs the `MANAGE_ONGOING_CALLS` app-op.
  The fallback uses `TelecomManager.acceptRingingCall` and `endCall`.
- Background wake after iOS terminates the app is untested. A suspended app is covered: the
  gateway notifies the wake characteristic and iOS wakes the app, which then reports the call
  to CallKit (checked on the iPhone 13 with the screen locked). After termination, a pending
  `connect()` to the known peripheral should relaunch the app, but this needs a device test:
  lock the iPhone for 15 minutes, then call the Note 10+.
- The Bluetooth link times out every few minutes and reconnects within 1 to 8 seconds, also
  with a strong signal (RSSI around -60 dBm). The gateway asks for a 5-second supervision
  timeout and the 1M PHY, and the client keeps CallKit calls for 20 seconds and holds the
  "out of range" alert for a minute, so a short drop stays invisible. The cause is not found
  yet. One timeout came 2 seconds after the Note 10+ reconnected to Wi-Fi.
- The Android gateway keeps its static key in plain `SharedPreferences`. Move it to the
  Android Keystore before release.
