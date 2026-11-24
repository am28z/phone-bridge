# Installing the iPhone app

The Android app is a plain APK, so it installs anywhere. The iPhone app is the hard part:
iOS runs only apps signed by Apple-issued certificates. This page compares the ways to get
Phone Bridge onto an iPhone and recommends one for each stage.

## Recommendation

- **Now, for your own iPhone:** build from Xcode with the free Personal Team, then move to
  SideStore so the app re-signs itself on the phone without a Mac.
- **For release to other people:** join the Apple Developer Program ($99 a year), ship through
  TestFlight first, then the App Store. iTell, the closest competitor, is on the App Store with
  the same CallKit design, so the category is accepted.

## Options compared

| Way | Cost | Re-sign needed | Mac needed after setup | Who can install | Limits |
|---|---|---|---|---|---|
| Xcode, free Personal Team | Free | Every 7 days | Yes, weekly | Devices you plug in | 3 sideloaded apps per device, 10 app IDs per week |
| SideStore with a free Apple ID | Free | Every 7 days, on the phone | No | Each user with their own Apple ID | Same limits as Personal Team; setup takes about 20 minutes per user |
| TestFlight (Developer Program) | $99/year | Builds last 90 days | No | Up to 10,000 people through a public link | Beta review for the first build |
| App Store (Developer Program) | $99/year | No | No | Anyone in supported storefronts | Full App Review |
| Ad hoc (Developer Program) | $99/year | Yearly | No | Up to 100 registered devices | Each device ID must be added by hand |

## Why not other routes

- **Enterprise certificates** are for a company's own employees. Distributing to the public
  with one breaks Apple's terms, and Apple revokes such certificates without notice, which
  stops the app on every phone at once.
- **EU alternative marketplaces** serve only users with an EU Apple account.

## What the paid program also unlocks

These matter for product quality, not just installation:

- **PushKit (VoIP pushes)** lets iOS start the app for an incoming call even after the user
  swipes it away in the app switcher. Phase 1 works without it: Core Bluetooth state restoration
  wakes the app, which is why onboarding asks users to keep the app open in the background.
  PushKit also needs a push sender, which the current serverless design does not have.
- **Communication Notifications** (sender photo on SMS notifications). It is unverified whether
  the free Personal Team can sign this entitlement.
- **One-year signing**, so nobody has to re-sign every week.

## Enrollment

The Developer Program requires an Apple ID and a payment method from a supported country.
Check that you are eligible before you plan a release date around it.
