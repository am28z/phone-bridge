# CLAUDE.md — Phone Bridge

## Product

A competitor to iTell. An Android phone that holds the physical SIM acts as a cellular gateway. An iPhone without a SIM receives calls, SMS, contacts and call history from it over Bluetooth LE, and presents them so the iPhone user feels they are using the iPhone's own Phone, Contacts and Messages experience.

One React Native codebase, two roles chosen by platform:

* Android build = Gateway: telephony, SMS, contacts, call log -> BLE
* iOS build = Client: BLE -> CallKit, Contacts, notifications, iOS-native UI

## Personal project — no work accounts (highest priority)

* This is a personal project. Nothing may be linked to Technance: no Technance Expo account or organization, GitHub org, Apple team, email address, or any work credential.
* Nothing goes to Expo's servers. Do not run `expo login`, `eas init`, `eas build`, `eas update` or `eas submit`. No `owner`, `extra.eas.projectId` or `updates.url` in the app config. Builds are local only (`npx expo prebuild`, `npx expo run:android`, `npx expo run:ios`). Set `EXPO_NO_TELEMETRY=1` in the project environment. If an Expo account ever seems necessary, stop and ask me first.
* Before the first commit, set a repo-local git identity (`git config user.name` / `git config user.email`) to my personal details. Ask me for the email. Never use a technance.com address. Check `git config user.email` before every push.
* Before creating the GitHub repo, run `gh auth status` and confirm the active account is my personal one. If it isn't, stop and tell me; do not switch accounts yourself. Create the repo under my personal user, never under an organization.
* Bundle identifier and Android applicationId must not contain "technance". Ask me which personal reverse-domain to use.
* Apple signing: my personal Apple ID's Personal Team only.

## Communication

* Talk to me in Persian. All code, comments, commit messages and docs in English.
* App UI is bilingual (Persian + English) from day one. RTL must be correct on both platforms.

## Fixed decisions (do not change without a new, stated reason)

* Phase 1 (MVP): SMS receive/send, contacts sync, call log, incoming-call ringing on the iPhone, call control (answer, reject, end, dial). No ADB, no call audio.
* Phase 2: two-way call audio via Wireless debugging (ADB client inside the app, scrcpy-server approach). No root.
* Transport: BLE L2CAP CoC with two channels (control, audio). iPhone = central, Android = peripheral that publishes its PSM. Opus 16-24 kbps for audio in Phase 2.
* Security from day one: QR pairing, X25519 key exchange, AES-256-GCM on every payload. Versioned binary protocol.
* JS never touches audio. BLE, telephony, SMS, CallKit and audio live in native code (Kotlin/Swift). JS sends commands and receives events only.
* Android permissions and flows follow Google Play's SMS / Call Log policy from the start.
* iOS signing: free Apple Personal Team for now. Phase 1 must not depend on paid-only capabilities (PushKit etc.). If a feature needs one, flag it instead of adding it.

## Test devices

* iPhone Air, iOS 26
* Samsung Galaxy Note 10+ (SM-N975F, Exynos), Android 12, connected to this computer over USB (adb)

## Core requirement: the iOS side must feel 100% native

Rule: wherever iOS offers real system UI, use it. Build a faithful replica only where no system API exists. Never hand-draw iOS chrome that exists natively.

### Real system UI (use it, never redraw it)

* Calls: CallKit (CXProvider, CXCallController). Report calls with a `.phoneNumber` CXHandle in E.164 so iOS shows the caller's name and photo from the iPhone's own Contacts. Set `includesCallsInRecents = true` so calls appear in the Phone app's Recents. Handle INStartCallIntent (call back from Recents) by sending a dial command to the gateway.
* Background ringing without PushKit: the app is woken by Core Bluetooth (bluetooth-central background mode + state preservation/restoration) and then calls `reportNewIncomingCall`. Known limit: if the user force-quits the app, iOS will not relaunch it for Bluetooth events. Onboarding must explain this clearly.
* Contacts: write gateway contacts into the iPhone's Contacts with CNContactStore (requires full Contacts access). Idempotent, de-duplicate by phone number, keep track of what we created so the user can remove all of it. Show cards with CNContactViewController, pick with CNContactPickerViewController.

### Faithful replicas (no system API exists)

* Messages: SMS cannot be inserted into Apple's Messages app. Build conversation list + thread screens that match the current iOS 26 Messages app.
* SMS notifications: Communication Notifications (INSendMessageIntent + `UNNotificationContent.updating(from:)`) so they show the sender's contact photo like Messages; one threadIdentifier per conversation. Verify this capability works with Personal Team signing; if it doesn't, fall back to standard notifications and tell me.
* In-app keypad and call history screens: match the iOS 26 Phone app.
* I will give you screenshots of my iPhone's Phone and Messages apps (light, dark, Persian, English). They are the reference. Match layout, spacing, typography, colors, SF Symbols, dark mode, Dynamic Type and RTL against them.

### How to get there with React Native

* Prefer libraries that render real UIKit/SwiftUI: native stack with large titles and the native search bar, native bottom tabs (iOS 26 Liquid Glass tab bar), native context menus and action sheets, SF Symbols, SwiftUI components via Expo UI where useful.
* Before adding any library, check that its current version supports iOS 26 / Liquid Glass and the New Architecture, and tell me what you checked.
* If a screen cannot reach system fidelity in RN, propose writing it in SwiftUI and hosting it in RN, and explain why.

## Android (gateway)

* Minimal UI: onboarding, permissions, QR pairing, connection status, logs. Material 3, Persian/English.
* Foreground service for BLE and telephony. Battery-friendly, survives Doze; Samsung battery-optimization guidance in onboarding.
* Evaluate Android's official companion-device path for call control (CompanionDeviceManager association + InCallService with CALL_COMPANION_APP) before falling back to other APIs. Verify on Android 12 first.
* Keep docs/permissions.md listing every permission, why it is needed, and the user-facing explanation (for the Play declaration form).

## Stack

* React Native latest stable, New Architecture, TypeScript strict.
* Expo with prebuild + dev client (not Expo Go), local builds only, no EAS. Native code as Expo Modules (Swift/Kotlin) under /modules.
* Protocol definitions in /packages/protocol, with matching Kotlin and Swift implementations and round-trip tests.
* iOS builds require Xcode on macOS.

## Repo and GitHub

* Git from the first commit, conventional commits.
* .gitignore for RN/Expo/Android/iOS. Never commit keystores, .env, provisioning profiles or signing files.
* Remote: a new private repo on my personal GitHub account, created with `gh repo create` only after the `gh auth status` check above. Never ask me for, print, or store a token.

## Working style

* Before using any API, confirm it exists and works on iOS 26 and Android 12+. If something needs root or a paid Apple account, say so plainly.
* Small steps; every step builds and runs on the real devices. After each step, tell me what changed and how to test it on the phones.
* Use adb to install and read logcat on the Note 10+.

@AGENTS.md
