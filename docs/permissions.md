# Permissions

Every permission the apps request, why the app needs it, and the text a user sees. The Android
entries double as input for the Google Play permissions declaration form.

## Android gateway

The gateway qualifies for Google Play's SMS and Call Log exception for **connected-device
companion apps**: it relays SMS, calls and the call log to the user's own paired iPhone and
never sends them anywhere else. No server is involved.

| Permission | Why the app needs it | User-facing explanation |
|---|---|---|
| `BLUETOOTH_ADVERTISE` | Advertise the gateway so the paired iPhone can find it. | Lets your iPhone find this phone over Bluetooth. |
| `BLUETOOTH_CONNECT` | Open the GATT server and the L2CAP channel to the iPhone. | Lets your iPhone connect to this phone over Bluetooth. |
| `RECEIVE_SMS` | Forward each incoming SMS to the iPhone as it arrives. | Shows new texts, including one-time codes, on your iPhone. |
| `READ_SMS` | Send existing conversations to the iPhone after pairing. | Shows your existing conversations on your iPhone. |
| `SEND_SMS` | Send replies written on the iPhone through this phone's SIM. | Lets you reply from your iPhone using this phone's number. |
| `READ_CONTACTS` | Send contact names and photos to the iPhone. | Shows names and photos for calls and texts on your iPhone. |
| `READ_CALL_LOG` | Send call history; read the caller's number when a call rings. | Shows recent calls and who is calling on your iPhone. |
| `READ_PHONE_STATE` | Detect ringing, answered and ended calls; read SIM and signal info. | Lets your iPhone ring when this phone rings. |
| `READ_PHONE_NUMBERS` | Read the SIM numbers to label each line on the iPhone. | Shows which SIM a call or text came in on. |
| `ANSWER_PHONE_CALLS` | Answer, decline and end calls from the iPhone. | Lets you answer and end calls from your iPhone. |
| `CALL_PHONE` | Place calls dialed on the iPhone. | Lets you make calls from your iPhone using this phone's number. |
| `CALL_COMPANION_APP` | Let Telecom bind the companion `InCallService` for full call control and DTMF. | Lets your iPhone control calls, including the keypad during a call. |
| `FOREGROUND_SERVICE`, `FOREGROUND_SERVICE_CONNECTED_DEVICE` | Keep the Bluetooth link alive with the screen off and in Doze. | Keeps the connection to your iPhone running in the background. |
| `POST_NOTIFICATIONS` | Show the ongoing connection notification and the hotspot prompt. | Shows the connection status and requests from your iPhone. |
| `RECEIVE_BOOT_COMPLETED` | Restart the gateway after the phone restarts. | Reconnects to your iPhone after a restart. |
| `REQUEST_COMPANION_RUN_IN_BACKGROUND` | Run in the background as a companion app. | Keeps the connection to your iPhone running in the background. |
| `ACCESS_WIFI_STATE` | Read whether the personal hotspot is on. | Shows the hotspot state on your iPhone. |
| `MODIFY_AUDIO_SETTINGS` | Raise the alarm volume for "Ring Android Phone". | Lets your iPhone make this phone ring so you can find it. |
| `ACCESS_NOTIFICATION_POLICY` | Silence this phone while the iPhone rings (planned). | Keeps this phone quiet while your iPhone handles the call. |

Phase 2 adds no manifest permission. Call audio runs in a helper process started through
Wireless debugging, which the user turns on and pairs once. See `docs/research/call-audio.md`.

## iOS client

| Key or capability | Why the app needs it | User-facing explanation |
|---|---|---|
| `NSBluetoothAlwaysUsageDescription` | Connect to the gateway, also in the background. | Phone Bridge connects to your Android phone over Bluetooth to receive its calls and messages. |
| `NSContactsUsageDescription` | Add gateway contacts to the iPhone's Contacts and look up sender names. | Phone Bridge adds your Android phone's contacts to this iPhone so calls and messages show names and photos. |
| `NSCameraUsageDescription` | Scan the pairing QR code. | Phone Bridge uses the camera to scan the pairing code shown on your Android phone. |
| Notifications (runtime prompt) | SMS, left-behind and low-battery alerts. | Shown by iOS. |
| `UIBackgroundModes: bluetooth-central` | Let Core Bluetooth relaunch the app so calls ring without PushKit. | None. |
| `NSUserActivityTypes: INStartCallIntent` | Call back from the Phone app's Recents. | None. |

The Persian text for each usage description is in `locales/fa.json`.
