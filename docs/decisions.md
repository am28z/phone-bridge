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
- Why the iPhone side of the Bluetooth link fails, up to once a minute. See "The Bluetooth
  link" below for what is known and the tests that are left.
- The Android gateway keeps its static key in plain `SharedPreferences`. Move it to the
  Android Keystore before release.

## The Bluetooth link (2026-11-28)

The link between the iPhone 13 (iOS 27.2.1) and the Note 10+ (Android 12) times out between
once a minute and once every ten minutes with both phones on a desk, depending on the hour.
One night of tests on that desk, with a signal between -47 and -77 dBm, showed where the
problem sits and led to the decisions below. `docs/testing-on-devices.md` describes the
tools.

### What the tests showed

- Every drop is a supervision timeout, reported by both phones (HCI reason 0x08 on Android,
  `CBError.connectionTimeout` on iOS). Nothing in either phone's host log precedes it.
- A new connection works 0.4 s after the timeout, so the radio path is fine. Links with a
  5 s supervision timeout also die: the iPhone stops serving one connection and does not
  come back to it.
- Over 94 drops the link lived 67 s on average, and the lifetimes fit a constant risk per
  second. There is no fixed period and no timer per connection.
- The rate fell through the night as the iPhone sat untouched: 12 to 16 timeouts per quarter
  hour until 03:30, then 9, 6, 1, 2 and 1 per quarter hour until 05:15. The busiest
  quarter hours of the night were the ones in which the iPhone was in use or the Mac was
  installing apps on it, launching them or reading files from it. The next morning showed
  that the Mac is not needed for a busy period: between 11:08 and 11:40 the link was lost
  66 times in 58 outages, and 41 of those outages came while the Mac was asleep. The phones
  were off the desk for part of that half hour and the signal was not logged, so distance
  may explain part of the count. What makes a period busy is not known.
- Losses also come in bursts. In that half hour, five outages held two to four losses in a
  row, each new link dying within a second or two. The longest lasted 8.4 s. It ran on a
  build that forgot the remembered PSMs in a burst (see the decisions below). The build
  that keeps them has not met a burst yet.
- The losses are per link, not a blackout of the iPhone's radio. For five minutes that
  night the iPhone held two links at once: one to the Note with a 5 s supervision timeout
  and one from the Mac with 720 ms. The link to the Note went silent for 5 s seven times,
  each time inside a Mac session that stayed up. This was measured only while the iPhone
  held both links, and it does not show which end of the silent link went quiet.
- New links are not more fragile than old ones. Of 126 timeouts on 2026-11-28, 31 came
  within 5 s of connecting, where a constant risk gives 10. But of 22 links made on
  purpose, by ending the link from the gateway every 25 s, one died within 5 s, and in a
  quiet hour the night before none of ten did. The losses cluster in time, and a cluster
  takes several links in a row.
- Locking, unlocking and using the iPhone do not provoke the losses. In that morning's log
  a timeout came within 10 s of the iPhone locking 8 times of 15, which looked like a
  cause. Tested on purpose the same day, with both phones on a desk, it was not one: three
  timeouts in five minutes with the iPhone locked and untouched, two with the iPhone
  unlocked and locked nine times, and two with the iPhone in active use. The morning's
  locks fell in the minutes in which the phones were being carried, when timeouts were
  frequent anyway.
- On a desk the losses come at a strong, steady signal. With the gateway reading the signal
  once a second (`--ez signal true`), the link was lost twice in eight minutes, at -44 and
  -49 dBm, while the median over those minutes was -43 dBm. Single reads far below the
  median, down to -98 dBm, turn up in about a quarter of the ten-second windows. What they
  are is not known.
- What makes the bad minutes is still open. They came while the phones were off the desk,
  and the signal strength was not logged then.
- Two things do not explain the losses. The app's own traffic does not: in a burst, each
  loss came 6 to 11 s after the connect, with nothing sent in between. The gateway's status
  message, sent every 60 s, does not either: the timeouts are not locked to its clock.

| Changed | Result |
|---|---|
| Note's Wi-Fi off (it was on 2.4 GHz, channel 1) | No change, in either direction of the link |
| Gateway stops advertising while connected | No clear change |
| Connection interval 15, 30 or 45 ms | No clear change |
| 1M PHY instead of 2M | Not possible: iOS refuses it as central and as peripheral |
| Roles reversed (Note central, iPhone peripheral) | Still drops: links lived 9, 59, 40, 49, 37, 28 and 13 s |
| Wi-Fi traffic to the iPhone (pings up to 640 kbit/s) | No clear change |
| A Mac as central to the Note, 5 s timeout | No drop in 14 minutes, while the iPhone's link to the same Note dropped 10 times |
| A Mac as central to the iPhone, 720 ms timeout | 5 drops in 6 minutes |
| iPhone app suspended, its own central idle, link held by the Note | Still drops: 2 in 11 minutes in a quiet hour, and a third after the Mac began to poll the iPhone over USB |

The problem follows the iPhone, not the Note and not the role. At a drop the Mac's Bluetooth
log shows the iPhone going silent at full signal strength: 20 or more connection events in a
row with no packet at -37 dBm.

The app's own central role is very unlikely to be the cause. In the last test the app was
suspended, with no scan, no connection and no pending connection of its own. The Note
connected to the app's probe service and that link still timed out. The test has limits:
the link ended on a service the app offers, it had no control phase in the same hour, and
no third device has held a link to the Note as central. The likely cause is iOS, its
Bluetooth controller, or something else running on this iPhone.

A report on Apple's developer forums from August 2026 describes the same pattern on a Mac
with the same Bluetooth chip family as the iPhone 13 (BCM4387): a peripheral that stops
receiving at full signal strength, with no answer from Apple
(https://developer.apple.com/forums/thread/843320).

### Decisions

- For now the gateway does not ask for other link parameters, so iOS's own 30 ms interval
  and 720 ms supervision timeout stay. This choice is provisional. Android's presets all
  carry a 5 s timeout, and a drop then costs 7.7 s instead of 2 s. The only like-for-like
  comparison, two 20-minute blocks in a quiet hour, favoured 5 s: 1 drop and 7.7 s lost,
  against 8 drops and 18.3 s. In a busy hour the two timeouts ran side by side on different
  links: the Mac's 720 ms link to the iPhone dropped 5 times in 6 minutes while the
  iPhone's 5 s link to the Note dropped 7 times in 5 minutes, which is about 2 s lost per
  minute against 11 s. The short timeout is the default because busy hours are when the
  phone is in use. `--ez linkParameters true` switches back for a longer comparison.
- The gateway no longer asks for the 1M PHY. iOS answers every request with 2M.
- The iPhone remembers the gateway's L2CAP PSMs and opens the control channel right after
  reconnecting, while GATT discovery runs beside it. The session is back about 1.2 s after
  the timeout, down from 2.5 s.
- The remembered PSMs belong to the gateway, not to one peripheral. The Note changes its
  advertising address about every 15 minutes (899 s seven times in a row, 10.5 minutes
  once), and iOS then reports the gateway as a new peripheral. The first version kept the PSMs per peripheral, so the first drop after each
  address change, at most four an hour, went through full discovery and took 2.6 to 3.0 s
  (three of three on 2026-11-28). With the PSMs kept per gateway the same case took 1.3 to
  1.8 s (three of three). The control channel can now open before the gateway ID is read.
  This gives nothing away: `Hello` is a plaintext frame, and the ID is a GATT value that
  any device can copy, so the ID check was never a defence. On a device that is not the
  gateway the open or the handshake fails, and the ID check then ends the link.
- A remembered PSM that fails stays remembered. A failure has two causes, and iOS reports
  both with the same error: the gateway restarted and listens on new PSMs, or the link died
  under the open. In the first case discovery reads the current PSM on the same link. After
  two failures in a row, the next link reads the PSM before it opens anything. An earlier
  version forgot the PSM whenever a link ended before discovery had confirmed it. That cost
  the fast reconnect in bursts of losses, which is when it matters most.
- A drop must not lose or repeat an action. The rules are in `PROTOCOL.md` under "Delivery
  across link drops": the client queues commands while the link is down and sends recent
  ones again, the gateway carries out each request once and checks which call a command
  names, and the gateway repeats the call state when a session starts.
- An SMS that arrives during a drop gets its notification from the sync that follows.
- The iPhone UI keeps showing "connected" for 4 s after a link loss. Messages show
  "sending" until the gateway answers or 20 s pass.
- The gateway keeps recording a call for 3 s after the audio channel closes, so a drop
  does not restart the recorder.

### Checked, and not checked

- On an Android emulator with a headless client (`tools/gateway-test-client`): a ringing
  call is repeated after a reconnect, a call that ended during a drop is reported as ended,
  a command for another call is ignored, and a repeated SMS or dial request is carried out
  once.
- On the iOS simulator against the emulator: a message sent during an outage goes out once
  after it, a recent command with no reply is sent again, an answered one is not, a message
  that arrives during an outage is announced, and the status stays steady for 4 s.
- On the phones: the reconnect time and the default link parameters. The morning after, the
  builds from that night ran together for the first time: four drops in seven minutes came
  back after 2.6, 1.2, 1.2 and 1.8 s, and the first of them followed an address change.
- A real call on the phones, 2026-11-28 12:06, 25 s long and answered on the iPhone. The
  link dropped while the call rang. The gateway repeated the ringing call after the
  reconnect, and CallKit kept showing one call. Answering from the iPhone worked. The link
  dropped again 1.4 s after the call became active: the iPhone sent the answer again and
  the gateway's recorder kept running. The iPhone's counters show about 1 s of silence
  around that drop and none in the 15 s after it. What the owner heard is not recorded,
  and the test tone was on.
- Not checked: a call that ends during a drop, on a real iPhone.
- On the phones, 2026-11-28, PSMs remembered per gateway: the first outage after an address
  change used the remembered PSM three times of three (1.8, 1.3 and 1.5 s), and once more
  with the final build after a forced address change (1.4 s). After a restart of the
  gateway app the iPhone's open with the old PSM failed (`Unknown error`), discovery read
  the new PSM on the same link, and the session was up 2.8 s after the link loss.
- With the final build, 12 natural drops in 14 minutes all came back through the remembered
  PSM (median 1.2 s, longest 1.8 s), one of them after a natural address change (1.5 s).
  Once a link died before discovery had confirmed the PSM, and the next link still used
  it. A burst of several losses in a row has not come yet.

### Scaffolding to remove when the investigation ends

`LinkProbe.swift`, `RadioWatch`, `LinkProbe.kt`, the `-phonebridge.centralOff` launch
argument and the `bluetooth-peripheral` background mode in `app.json` exist only for these
tests. The adb test switches on the gateway and the two tools under `tools/` are worth
keeping.

