# Installing the iPhone app

The Android app is a plain APK, so it installs anywhere. The iPhone app is the hard part.
iOS runs only apps signed with an Apple-issued certificate. This page compares the ways to get
Phone Bridge onto an iPhone and recommends one for each stage.

"Free" on this page means free for both sides: neither the maintainer nor the user pays for the
Apple Developer Program.

## Recommendation

- **Your own iPhone, during development:** build from Xcode with the free Personal Team.
- **Free public release:** attach an unsigned Release build (`PhoneBridge.ipa`) to each GitHub
  release and publish an AltStore-format source file. Each user signs the app with their own free
  Apple ID through SideStore, which refreshes the signature on the phone. AltStore Classic is the
  second choice for users who keep a computer on the same Wi-Fi.
- **Paid release, if one-tap install becomes worth $99 a year:** join the Apple Developer
  Program, ship through TestFlight first, then the App Store. iTell, the closest competitor, is on
  the App Store with the same CallKit design, so Apple accepts the category.

## No free route gives a one-tap install

Every free route turns the user's own Apple ID into a free developer account and signs the app
with it. That account has fixed limits:

- The signature lasts 7 days. After that the app does not open until it is signed again.
- A device can hold 3 apps signed this way. SideStore or AltStore itself takes one of them.
- An Apple ID can register 10 App IDs in a rolling week. Updates of an installed app reuse its
  App ID.
- iOS 16 and later require **Developer Mode** (**Settings** > **Privacy & Security**) before a
  developer-signed app runs.
- The first setup needs a computer, once for SideStore and on every refresh for AltStore.

The weekly refresh is the price of free distribution. The App Store and TestFlight remove it,
and nothing free does on iOS 26.

## Phone Bridge needs no paid capability

The app signs with a free account today, and a re-signer has nothing to strip:

- `ios/PhoneBridge/PhoneBridge.entitlements` is empty, and the project has one app target with
  no extensions.
- CallKit needs only the `voip` background mode. The Bluetooth background modes are also
  `Info.plist` keys, not entitlements. Incoming calls ring through CallKit on the owner's
  iPhone 13 with Personal Team signing.
- Communication Notifications need an entitlement that a free account may not be able to sign.
  The app falls back to standard notifications without it (see `decisions.md`).

Re-signers may change the bundle identifier. The Keychain service name
(`modules/phone-bridge/ios/Keychain.swift`) and the Bluetooth restore identifier
(`modules/phone-bridge/ios/Constants.swift`) are constants, so a changed bundle identifier does
not break them. Keychain items belong to the signing team, though. If a user re-signs with a
different Apple ID, the app loses its pairing keys and the user must pair again.

## An expired signature means missed calls

When the 7-day signature lapses, iOS refuses to launch the app, so Core Bluetooth cannot wake it
for an incoming call. Nothing on the iPhone says why. Calls ring only on the Android phone.

The app needs to warn about this before it happens. The plan is to read the expiry date from the
app's embedded provisioning profile, show a warning a few days ahead, and send the date to the
gateway so the Android phone can remind the user too. None of this is built yet.

## Options compared

| Way | Cost | Re-signing | Computer | Who can install | Limits |
|---|---|---|---|---|---|
| Xcode, free Personal Team | Free | Every 7 days, from Xcode | Mac, every week | Devices you connect | Build from source. 3 apps, 10 App IDs a week |
| SideStore, free Apple ID | Free | Every 7 days, on the phone | Once, for the pairing file (Windows, macOS, Linux, Chromebook) | Anyone with an Apple ID | SideStore takes 1 of 3 app slots. LocalDevVPN must be on to install or refresh. Public beta |
| AltStore Classic, free Apple ID | Free | Every 7 days, through AltServer | Mac or Windows on the same Wi-Fi, every week | Anyone with an Apple ID | AltStore takes 1 of 3 app slots. Needs iOS 17.4 or later |
| TestFlight (Developer Program) | $99 a year | Each build lasts 90 days | None | Up to 10,000 people through a public link | Beta review for the first build |
| App Store (Developer Program) | $99 a year | None | None | Anyone in supported storefronts | Full App Review |
| Ad hoc (Developer Program) | $99 a year | Yearly | None | Up to 100 registered devices | Each device ID added by hand |

SideStore needs a computer once. The desktop tool iloader installs SideStore and writes the
pairing file that lets SideStore refresh apps on the phone afterward.

## How the free release works

None of these steps exist yet.

1. Build a Release configuration with signing turned off: `npx expo prebuild --platform ios`,
   then `xcodebuild archive` with `CODE_SIGNING_ALLOWED=NO`. Put `PhoneBridge.app` in a `Payload`
   folder and zip it as `PhoneBridge.ipa`.
2. Attach `PhoneBridge.ipa` to a GitHub release.
3. Add the release to the source file. AltStore's format lists each app's `bundleIdentifier` and
   `appPermissions`, plus a `versions` array with `version`, `buildVersion`, `date`,
   `downloadURL`, and `size`. The newest version goes first. AltStore refuses to install an app
   whose entitlements and privacy keys do not match `appPermissions`.
4. Users add the source URL in SideStore or AltStore once. New versions then appear in the app.
   Users who prefer another signer can download the IPA directly.

The release assets and the source file must be public. The repository is private today, so this
route needs a public repository and a license. GitHub-hosted macOS runners cost nothing on public
repositories. Building on the Mac and uploading with `gh release upload` works from the start.

## Not verified yet

- SideStore on iOS 27. The latest release, 0.7.0-alpha (September 2026), does not mention it.
  The owner's iPhone 13 runs iOS 27.2.1 and is the first test.
- SideStore reading an AltStore-format source. Many public sources serve both stores, but
  SideStore's docs do not state the format.
- An incoming call after a refresh reinstalls the app, before the user opens it again.
- A Release build that starts without Metro. Every device test so far used the dev client.
- Free-account signing for users in sanctioned regions. Apple has refused developer services for
  accounts it has not cleared under sanctions, and the reports do not say whether free signing is
  affected.

## Why not other routes

- **Enterprise certificates and paid signing services.** Enterprise certificates are for a
  company's own employees. Public distribution with one breaks Apple's terms. Apple revokes such
  certificates without notice, which stops the app on every phone at once. Signing services sell
  installs under these certificates, charge the user, and the user cannot check what was added to
  the app.
- **EU alternative marketplaces.** AltStore PAL serves only users with an EU Apple account, and
  the developer still needs the paid program to have the app notarized.
- **LiveContainer.** It runs several apps inside one app slot. Phone Bridge depends on CallKit and
  on Bluetooth waking the app in the background, and neither has been tested for an app running
  inside LiveContainer. Install Phone Bridge as its own app.
- **Remote AltServer.** AltStore Classic 2.3 can refresh apps through a remote server without a
  computer. The AltStore docs do not say who runs that server. Keep it off the recommended path
  until it is clear where the user's Apple ID session goes.
- **TrollStore.** It installs apps permanently, but only on iOS 17.0 and earlier. Phone Bridge
  needs iOS 26.

## What the paid program also unlocks

These matter for product quality, not just installation:

- **PushKit (VoIP pushes)** lets iOS start the app for an incoming call even after the user
  swipes it away in the app switcher. Phase 1 works without it: Core Bluetooth state restoration
  wakes the app, which is why onboarding asks users to keep the app open in the background.
  PushKit also needs a push sender, which the current serverless design does not have.
- **Communication Notifications** (sender photo on SMS notifications).
- **One-year signing**, so nobody has to re-sign every week, and no expired-app missed calls.

## Enrollment

The Developer Program requires an Apple ID and a payment method from a supported country.
Check that you are eligible before you plan a release date around it.

## Sources

Checked on 2026-11-28.

- [SideStore releases](https://github.com/SideStore/SideStore/releases)
- [SideStore prerequisites](https://docs.sidestore.io/docs/installation/prerequisites) and
  [FAQ](https://docs.sidestore.io/docs/faq)
- [iloader](https://github.com/nab138/iloader)
- [AltStore release notes](https://faq.altstore.io/release-notes/altstore),
  [App IDs](https://faq.altstore.io/altstore-classic/app-ids), and
  [Remote AltServers](https://faq.altstore.io/altstore-classic/remote-altservers)
- [AltStore: Make a source](https://faq.altstore.io/developers/make-a-source)
- [Apple Developer Forums: OFAC sanctions error](https://developer.apple.com/forums/thread/811030)
