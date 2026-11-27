# How to run Phone Bridge on your phones

This guide installs the gateway on the Galaxy Note 10+ and the client on an iPhone, pairs
them, and checks each Phase 1 feature. It takes about 20 minutes the first time.

## Before you start

- The Mac has Xcode 27, Node 24 and the Android SDK (already set up on this Mac).
- The Note 10+ is connected over USB with USB debugging on.
- The iPhone is connected over USB, or on the same Wi-Fi with wireless debugging in Xcode.
- Your personal Apple ID is signed in to Xcode under **Settings › Accounts**.

## Install the gateway on the Note 10+

1. Build the standalone APK:

	```bash
	cd android && ./gradlew :app:assembleRelease && cd ..
	```

2. Install it:

	```bash
	adb -s RF8N60SYT4E install -r android/app/build/outputs/apk/release/app-release.apk
	```

   The release APK is signed with the debug key, which is fine for your own phone. Google Play
   needs a release keystore, kept out of git.
3. Open **Phone Bridge** on the phone. Tap **Allow** under **Permissions** and accept each
   Android prompt.
4. Under **Battery optimization**, tap **Open** and set Phone Bridge to **Unrestricted**.
   On Samsung, also remove it from **Settings › Battery › Background usage limits › Sleeping apps**.
5. Under **Gateway**, tap **Turn on**. The status card shows **Waiting for iPhone** once paired,
   and a "Phone Bridge" notification stays in the status bar.

## Install the client on the iPhone

`app.json` sets `ios.appleTeamId` to the Personal Team (`4UKVU7CZ85`), so `npx expo prebuild`
writes it into the Xcode project. If Xcode reports "Unable to log in with account", sign in
again under **Settings › Accounts**. The session expires from time to time.

1. Find the iPhone's UDID:

	```bash
	xcrun devicectl list devices
	```

2. Build a Release app for that iPhone. Replace `<udid>` with the value from step 1:

	```bash
	cd ios && xcodebuild -workspace PhoneBridge.xcworkspace -scheme PhoneBridge -configuration Release -destination "id=<udid>" -derivedDataPath build/device -allowProvisioningUpdates build && cd ..
	```

3. Install it:

	```bash
	xcrun devicectl device install app --device <udid> ios/build/device/Build/Products/Release-iphoneos/PhoneBridge.app
	```

4. On the iPhone, open **Settings › General › VPN & Device Management** and trust your
   developer certificate the first time.
5. Turn on **Settings › Privacy & Security › Developer Mode** if iOS asks.

You can also open `ios/PhoneBridge.xcworkspace` in Xcode, choose the iPhone and the **Release**
build configuration, and press **Run**.

A Personal Team build expires after 7 days. Run it again from Xcode to renew it. See
`docs/distribution.md` for longer-lived options.

## Pair the phones

1. On the Note 10+, tap **Show pairing code**.
2. On the iPhone, open Phone Bridge and tap **Pair Android Phone**, then scan the code. You can
   also scan it with the iPhone's Camera app and tap the banner.
3. Allow notifications and contacts when iOS asks.

The tab bar accessory at the bottom shows the Android phone's name, battery and signal once
the phones are connected.

## Check each feature

| Feature | How to check | Expected result |
|---|---|---|
| SMS receive | Send a text to the Note 10+ from another phone. | An iPhone notification with the sender's name, and the message in **Messages**. A one-time code shows a **Copy Code** button. |
| SMS reply | Reply from the notification or from the conversation. | The other phone receives it from the Note 10+ number; the bubble shows **Delivered**. |
| Contacts | Open **Contacts**. Then open the iPhone's own Contacts app. | Android contacts in both places. **Settings › Remove Synced Contacts** removes only those. |
| Call log | Open **Calls**. | Recent calls from the Note 10+, missed calls in red. |
| Incoming call | Call the Note 10+ from another phone. | The iPhone rings with its own ringtone and the native call screen, also on the lock screen. |
| Answer, decline, end | Use the iPhone call screen. | The Note 10+ answers, declines or hangs up. Call audio stays on the Note 10+ until Phase 2. |
| Dial | Dial from **Keypad**, or call back from the iPhone Phone app's Recents. | The Note 10+ places the call. |
| Left-behind alert | Walk away with the iPhone until the link drops. | An "Android phone out of range" notification. |
| Find my phone | **Settings › Ring Android Phone**. | The Note 10+ rings at full volume for 30 seconds. |
| Hotspot | Toggle **Personal Hotspot**. | The Note 10+ shows a notification that opens its hotspot settings. |

## Call audio (experimental)

Hearing the caller on the iPhone needs a helper process on the Note 10+. Start it once after
each restart of the phone, with the USB cable connected:

```bash
tools/start-audio-helper.sh RF8N60SYT4E
```

The script prints `helper: connected to the app`. After that the cable can be unplugged. Call
the Note 10+, answer on the iPhone, and listen at the iPhone's ear or tap **Speaker**. The
caller still hears the Note 10+ microphone, not the iPhone.

Test in this order, because the Bluetooth link and CallKit have not run on real hardware yet:
pairing, then the **Connected** state in the tab bar accessory, then SMS, then calls. If a step
fails, send the output of `adb -s RF8N60SYT4E logcat -s PhoneBridge`.

On iOS, choose **Allow Full Access** when asked about contacts. With **Select Contacts**,
contact sync stays off.

Keep Phone Bridge running in the background on the iPhone. If you swipe it away in the app
switcher, iOS does not relaunch it for Bluetooth events, so calls cannot ring until you open it
again.

## Read logs

- Gateway: `adb -s RF8N60SYT4E logcat -s PhoneBridge`. Logs show counts and states, never
  message content.
- Client: in Xcode, open **Debug › Attach to Process › PhoneBridge** and filter the console
  for `[PhoneBridge]`.

## Test without phones

The simulator has no Bluetooth, so debug builds also speak the protocol over TCP:

1. Start an Android emulator, install the debug build, turn on the gateway, and run
   `adb forward tcp:47800 tcp:47800`.
2. In the iOS simulator app, open **Settings › Developer › Use test gateway over USB**.
3. Pair with the link from `adb logcat -s PhoneBridge | grep pairing-uri`, opened with
   `xcrun simctl openurl booted "<link>"`.
4. Drive the gateway with `adb emu sms send <number> "<text>"` and `adb emu gsm call <number>`.
