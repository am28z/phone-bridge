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
- Client, without Xcode: the app keeps its last log lines in a file. Copy it with
  `xcrun devicectl device copy from --device <udid> --domain-type appDataContainer --domain-identifier io.github.am28z.phonebridge --source "Library/Application Support/PhoneBridge/log.txt" --destination iphone-log.txt`.
  Times are UTC. `ble: disconnected (timeout)` is a lost link; `(gateway closed the link)`
  is a link the gateway ended.

## Test the Bluetooth link

These tools measure the link itself. They exist because the link between the iPhone 13 and
the Note 10+ times out up to once a minute (see "The Bluetooth link" in `docs/decisions.md`).

### Count drops

Record the gateway's log and the Bluetooth stack's disconnect lines:

```bash
adb -s RF8N60SYT4E logcat -b main -b system -v threadtime PhoneBridge:V bt_btm_sec:W '*:S'
```

A drop is a line with `Got uncommon disconnection reason:Connection Timeout`. The gateway
logs `ble: central disconnected`, `ble: central connected` and `session: established` around
it, and `ble: link interval ..., timeout ...` whenever the link's parameters change.

After a drop, `ble: link accepted` before `ble: wake subscribed` means that the iPhone opened
the control channel with the PSM it remembered. The other order means that it ran GATT
discovery first, which takes about 1.1 s longer. The iPhone's own log marks the fast case
with `ble: opening l2cap psm=N (remembered)`.

The Note changes its advertising address about every 15 minutes, and the iPhone then sees the
gateway as a new peripheral. The Note's Bluetooth process logs each change:

```bash
adb -s RF8N60SYT4E logcat -d --pid=$(adb -s RF8N60SYT4E shell pidof com.android.bluetooth) | grep "SetRandomAddressSetAdvRandAddr"
```

### Change the gateway's link behavior without a rebuild

The gateway listens for a broadcast that only `adb shell` and the system can send (the
receiver demands the `DUMP` permission). Every value is optional:

```bash
adb -s RF8N60SYT4E shell am broadcast -a io.github.am28z.phonebridge.LINK_TEST -p io.github.am28z.phonebridge --ez linkParameters true --es parameters balanced --ez drop true
```

| Extra | Effect |
|---|---|
| `--ez linkParameters true` | Ask the iPhone for other link parameters after each connect. Off by default. |
| `--es parameters balanced` | Which Android preset to ask for: `balanced` (the iPhone grants 45 ms), `high` (15 ms) or `low`. Each comes with a 5 s supervision timeout. |
| `--ez advertise false` | Stop advertising, so the iPhone cannot connect. |
| `--ez advertiseConnected false` | Stop advertising while a central is connected. |
| `--ez drop true` | End the iPhone's link now, so that it reconnects under the new values. |
| `--ez signal true` | Read the link's signal strength once a second, as the Note sees the iPhone. The gateway logs `ble: signal -71 to -58 dBm, median -63` every ten reads and adds the last read to `ble: central disconnected`. Off by default. |
| `--ez probe true` | Start the reverse-link probe (below). `--es probePriority high` and `--es probePhy 1m` change what it asks for. |

The switches reset to their defaults when the gateway app restarts. In zsh, put the command
in a function or type it in full: an unquoted variable that holds the whole command is not
split into words.

### Reverse the link

The probe makes the iPhone a peripheral and the Note the central, to see whether a problem
follows a phone or a role. It carries no app data.

1. Unlock the iPhone and start the app with the probe on. It stays on for two hours:

   ```bash
   xcrun devicectl device process launch --device <udid> --terminate-existing -- io.github.am28z.phonebridge -phonebridge.linkProbe YES
   ```

2. Wait until the gateway logs `session: established`, then start the probe on the gateway
   with `--ez probe true`. The gateway stops advertising, ends the iPhone's link and connects
   back to the address the iPhone used.
3. Read `probe:` lines in the gateway log. `probe: disconnected (status 0) after N s` is a
   lost link. Status 133 means the iPhone's address changed; turn the probe off, set
   `--ez advertise true`, wait for `session: established` and start the probe again.
4. Stop with `--ez probe false --ez advertise true`.

Add `-phonebridge.centralOff YES` to the launch arguments to keep the iPhone app's own
central idle for that launch: no scan, no connection to the gateway and no pending
connection. Use it to measure the iPhone with nothing but the probe running. Start the
app normally afterwards: an idle central never reconnects by itself.

Run these tests with the iPhone unlocked. `devicectl device process launch` cannot start an
app on a locked iPhone, and `--terminate-existing` ends the running app before the launch
is refused. iOS starts the app again by itself only for a Bluetooth event on a connection
the app still has or is waiting for. With an idle central there is none, and the app stays
closed until someone opens it.

### Connect from the Mac

`tools/link-test-mac` holds links from the Mac to the gateway and to the iPhone's probe and
logs every connect and disconnect. A third device shows which phone a problem follows.

```bash
tools/link-test-mac/build.sh
```

```bash
open -n "tools/link-test-mac/build/Phone Bridge Link Test.app" --args 900 /tmp/link-test.log both
```

The arguments are the run time in seconds, the log file, and `both`, `note`, `iphone` or
`scan`. macOS asks for Bluetooth permission the first time each build runs. The Mac's own
Bluetooth service logs why each link ended and its last 30 connection events:

```bash
/usr/bin/log show --last 10m --predicate 'process == "bluetoothd"' --style compact | grep -A1 "Disconnect OI_HCI_LM_HANDLE"
```

### Test the gateway without an iPhone

`tools/gateway-test-client` is a headless client that speaks the real protocol over the
development TCP link of a debug gateway build. With an Android emulator started with
`-no-audio`, it tests call and SMS handling without a sound and without a real SIM:

```bash
adb -s emulator-5554 forward tcp:47800 tcp:47800
```

```bash
adb -s emulator-5554 shell am broadcast -a io.github.am28z.phonebridge.LINK_TEST -p io.github.am28z.phonebridge --ez beginPairing true
```

```bash
swift build -c release --package-path tools/gateway-test-client
```

The second command opens pairing on a debug build; the pairing link then appears in
`adb logcat -s PhoneBridge` as `pairing-uri`. Feed the client commands on standard input
(`pair <link>`, `connect`, `disconnect`, `sms`, `dial`, `answer`, `reject`, `end`; the file
header lists them all) and drive the emulator's phone with `adb emu gsm call <number>`,
`adb emu gsm cancel <number>` and `adb emu sms send <number> <text>`.

## Test without phones

The simulator has no Bluetooth, so debug builds also speak the protocol over TCP:

1. Start an Android emulator, install the debug build, turn on the gateway, and run
   `adb forward tcp:47800 tcp:47800`.
2. In the iOS simulator app, open **Settings › Developer › Use test gateway over USB**.
3. Pair with the link from `adb logcat -s PhoneBridge | grep pairing-uri`, opened with
   `xcrun simctl openurl booted "<link>"`.
4. Drive the gateway with `adb emu sms send <number> "<text>"` and `adb emu gsm call <number>`.
