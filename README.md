# Phone Bridge

Phone Bridge puts an Android phone's SIM line on an iPhone. The Android phone stays in a bag
as a gateway. The iPhone rings for its calls through CallKit, shows its texts and one-time
codes, and syncs its contacts and call history. The two phones talk over Bluetooth LE with
end-to-end encryption and no server.

One React Native codebase builds both apps. The platform picks the role: the Android build is
the gateway and the iOS build is the client.

## Status

| Area | State |
|---|---|
| iOS client UI (Calls, Messages, Contacts, Keypad, Settings) in English and Persian | Done, checked on the iOS 26 simulator |
| Wire protocol (`packages/protocol`): pairing, X25519 handshake, AES-256-GCM, messages | Done, 37 Swift and 33 Kotlin tests |
| Pairing, SMS receive and reply, contacts and call-log sync | Working end to end between the simulator and an Android emulator |
| Bluetooth LE link (L2CAP) | Working between an iPhone 13 (iOS 27.2) and the Note 10+: pairing, encrypted link, auto-reconnect, live SMS |
| CallKit calls and call control | Working on the iPhone 13: rings on the lock screen (woken by a GATT notification), answer, end, dial |
| Data sources | The user picks Android, iPhone or both; contacts with the same number appear once |
| In-call screen | Built, opens by itself while the iPhone is unlocked: speaker, mute, keypad (DTMF), end |
| Hearing the caller on the iPhone (Phase 2) | Built, not yet confirmed by ear. The gateway captures the call downlink through a `shell` helper and streams Opus on a second L2CAP channel; the iPhone decodes it at the expected level. The helper is started over USB with `tools/start-audio-helper.sh` |
| Sending the iPhone's voice into the call (Phase 2) | Not built. The Samsung call-forwarding path did not engage; see `docs/research/call-audio.md` |
| Bluetooth link stability | The iPhone side drops the link: up to once a minute with both phones on a desk, and twice a minute in one half hour when they were moved (see `docs/decisions.md`). The session is usually back about 2 s after a drop: 0.7 s until both phones notice, then 1.2 s to reconnect (measured on the phones). Several drops in a row cost up to 8 s on an earlier build, and the current build has not met such a burst. Handling of commands, calls and messages across a drop is built and checked on the emulator and simulator, not yet with a real call. The cause on the iPhone is still open |

## Layout

- `src/`: the React Native app. `src/app/(client)` is the iPhone UI and `src/app/(gateway)`
  the Android UI.
- `modules/phone-bridge/`: native code. `ios/` is the Swift client (Core Bluetooth, CallKit,
  Contacts, notifications). `android/` is the Kotlin gateway (foreground service, BLE,
  telephony, SMS).
- `packages/protocol/`: the protocol spec, shared test vectors, and the Swift and Kotlin
  implementations.
- `tools/call-audio-probe/`: a shell-user probe for testing call-audio paths on a phone.
- `docs/`: decisions, permissions, installation options and research.

## Build

Builds are local. The project uses no Expo account and no EAS.

```bash
npm install
npx expo prebuild
npx expo run:android
npx expo run:ios
```

Metro must run on port 8082 on this Mac, because another project uses 8081:
`RCT_METRO_PORT=8082 npx expo start --dev-client --port 8082`.

To run the apps on the Note 10+ and the iPhone, follow `docs/testing-on-devices.md`.

## Tests

```bash
swift test --package-path packages/protocol/swift
android/gradlew -p packages/protocol/kotlin test
npx tsc --noEmit
```
