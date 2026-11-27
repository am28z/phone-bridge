# Call audio without root

Status: device checks T1–T3 run on the Note 10+ (2026-11-24). In-call tests C1–C4 run on
2026-11-27: both capture paths work; the Samsung injection path did not engage yet.

## Summary

- **Hearing the caller works without root.** A helper process started through Wireless
  debugging runs as the `shell` user, and `shell` holds `CAPTURE_AUDIO_OUTPUT`. It can open
  `VOICE_DOWNLINK` or `VOICE_CALL` during a call (scrcpy 3.2+ does the same).
- **Sending the iPhone user's voice into the call depends on the phone.** The standard path
  (in-call music to `TELEPHONY_TX`, or the Android 13 injection API) needs a `Telephony Tx`
  route in the vendor audio policy. Most Snapdragon phones have it. The Note 10+ (Exynos
  9825) does not, but it has a Samsung-private DSP path, `call_forwarding_primary`
  ("AP Rx -> CP Tx"), whose trigger is still being researched.
- **Fallbacks:** acoustic mode (speakerphone, the Android mic hears the iPhone audio) and
  listen-only mode. Setup picks the best method with a test call, as iTell does.

## Results on the Note 10+ (SM-N975F, universal9825, Android 12)

| Check | Result | Meaning |
|---|---|---|
| T1: Shell permissions | `CAPTURE_AUDIO_OUTPUT`, `MODIFY_PHONE_STATE`, `MODIFY_AUDIO_SETTINGS`, `WRITE_SECURE_SETTINGS` granted | Shell route is open on this firmware |
| T2: Audio policy | `Voice Call Mic` input; `Telephony Rx` input in `audio_policy_configuration_sec.xml`; no `Telephony Tx`, no `INCALL_MUSIC` | Capture is possible; the standard injection path is not |
| T3: Mixer paths | `call_forwarding_primary` (AP Rx -> CP Tx) and `call_forwarding_primary-mic` present | A Samsung-private injection path exists; trigger unknown |
| Vendor HAL strings | SELinux blocks `shell` from reading `/vendor/lib*/libaudioproxy.so` | Trigger must come from open-source HAL research |
| HAL dump | `dumpsys media.audio_flinger` prints `call forwarding: False` | The stock HAL has the call-forwarding mode from the Exynos reference HAL |
| Probe `query` as shell | Outputs: type 1 (earpiece), type 2 (speaker); no type 18 (`TYPE_TELEPHONY`). `getParameters("call_forwarding")` returns an empty string outside a call | Confirms the in-call music path is unavailable; the Samsung flag must be probed during a call |

### In-call results (2026-11-27, VoLTE call answered on the Note 10+)

The probe must attribute recording to the `com.android.shell` package. With the bare
`uid:2000` attribution, audio policy refuses: `startInput permission denied: recording not
allowed for attribution source ... packageName: uid:2000`. The probe now builds `AudioRecord`
with a context whose `getAttributionSource()` names `com.android.shell`, and fakes the
`ActivityThread` state the way scrcpy does. Playback modes must skip that fake state:
`AudioTrack` then fails in `AppOpsManager` static init.

| Check | Result | Meaning |
|---|---|---|
| C1: `rec-downlink` (`VOICE_DOWNLINK`) | 316,800 bytes in 10 s, peak 2413 while the caller spoke | **Hearing the caller works without root** |
| C2: `rec-uplink` (`VOICE_UPLINK`) | 320,000 bytes, peak 10112 while the owner spoke into the Note | Uplink capture works too |
| C3: `fwd-on`, then `media` | HAL logs `adev_set_parameters: enter with key(call_forwarding=true)`; the beeps played on the earpiece (`devices:0x1`). A later route change (speakerphone) applied `volte_cp_nb-dual-speaker`, not `call_forwarding_primary` | Setting the global key mid-call does not switch the HAL to the forwarding path |
| C4: `speaker` | Beeps on the loudspeaker during the call | Acoustic fallback is available |

The owner heard both beep rounds on the Note itself. Whether the caller heard them is not
recorded, so the next attempt checks the uplink objectively: record `VOICE_UPLINK` while
injecting and look for the 1 kHz tone, and watch `audio_route` for `call_forwarding_primary`.
The HAL prints every mixer path it applies at verbose level, so a successful trigger is
visible in logcat without anyone listening.

## What is built (2026-11-27)

Hearing the caller on the iPhone is built end to end:

1. `tools/start-audio-helper.sh` starts `AudioHelper` on the gateway with `app_process` as
   the `shell` user. The helper keeps running after the USB cable is unplugged, until the
   phone restarts. Starting it from inside the app over Wireless debugging is the next step.
2. The helper connects to the gateway app on loopback TCP port 47810. Both sides prove a
   per-install token (HMAC-SHA256 with fresh nonces) before any audio moves.
3. When a call is active and the iPhone has opened the audio channel and sent `start`, the
   app tells the helper to record `VOICE_DOWNLINK` (16 kHz mono, 20 ms frames).
4. The app applies gain control, encodes with `c2.android.opus.encoder` at 24 kbit/s, seals
   each packet with the session's audio key, and writes it on the audio L2CAP channel.
5. The iPhone decodes with `AVAudioConverter` and plays through `AVAudioEngine` inside the
   CallKit audio session.

Measured on the Note 10+ and an iPhone 13: the downlink arrives with peaks of 3,000 to 7,000
(of 32,767), the encoder produces about 55 bytes per frame during speech and 3 bytes during
silence, and the iPhone decodes the stream at the level the gain control targets. Whether the
audio is audible on the iPhone is not confirmed yet: the playback engine stopped whenever the
output route changed (receiver to speaker), which is fixed but not retested.

Sending the iPhone's voice into the call is not built.

## Samsung call-forwarding mode (Exynos)

In the open-source Exynos reference HAL, a CP call with `voice->call_forwarding == true` routes
to `DEVICE_CALL_FWD`, which builds the mixer path `call_forwarding_primary` (phone playback to
the call uplink) and `call_forwarding_primary-mic` (call downlink to the phone's capture
stream). The public code only shows the query key `call_forwarding`; the setter is most likely
`AudioManager.setParameters("call_forwarding=true")`. AudioFlinger requires only
`MODIFY_AUDIO_SETTINGS` for that key. Samsung's own `com.samsung.android.mdecservice` ("Call &
text on other devices") holds `MODIFY_AUDIO_ROUTING` and `MODIFY_PHONE_STATE`.

Probe during an answered call: query `call_forwarding`, set it to `true`, watch logcat for
`routed to call_forwarding_primary`, then record with `MIC` and play a tone with a normal
`AudioTrack`. Always set it back to `false` afterwards.

## Phase 2 architecture

- **App** (gateway foreground service): BLE, crypto, Opus, ADB client (libadb-android under
  Apache-2.0, or code adapted from Shizuku's Apache-2.0 `manager/adb`), InCallService.
- **Helper**: `app_process` as `shell`, loaded from the app's own APK. It moves PCM only
  (16 kHz mono, 20 ms frames) over an abstract `LocalSocket`, checks the peer uid, and on first
  run grants the app `WRITE_SECURE_SETTINGS` and the `MANAGE_ONGOING_CALLS` app-op.
- **Capture order**: `VOICE_DOWNLINK`, then `VOICE_CALL` (needs echo removal), then `MIC`
  with speakerphone.
- **Injection order**: Android 13 injection API, `AudioTrack` routed to `TYPE_TELEPHONY`,
  Samsung call-forwarding path, acoustic, listen-only.
- **Codec**: Opus VOIP, 16 kHz mono, 20 ms frames, 16–24 kbps, in-band FEC. Added latency
  budget about 110–180 ms per direction.

## Constraints

- Wireless debugging needs Wi-Fi. It turns off when Wi-Fi drops or the network changes, and
  on Android 11–12 it asks again for the network after every reboot. Keeping USB debugging
  on keeps adbd (and the helper) alive when Wi-Fi drops.
- Unused ADB keys expire after 7 days unless `adb_allowed_connection_time=0`.
- A proposal to bind adbd only to `wlan0` (after CVE-2026-0073) would break self-connection
  over loopback. Still under discussion as of July 2026.

## In-call test plan (needs the owner)

The probe in `tools/call-audio-probe` runs as the shell user through `app_process`, the same
way the Phase 2 helper will. Build it once with `tools/call-audio-probe/build.sh`. Each step
below takes about 10 seconds. Ask a friend to call the Note 10+, or call it from another phone,
and answer on the Note 10+.

1. In a second terminal, run `adb logcat | grep -i -E "call_forwarding|routed to|AudioRecord|abox|denied"`.
2. Run `tools/call-audio-probe/run.sh rec-downlink`. Talk on the other phone. The file
   `out/rec-downlink.wav` should contain the other phone's voice. The probe prints `(silence)`
   when it captured nothing.
3. Repeat with `rec-call`, `rec-uplink` and `rec-mic`.
4. Run `run.sh fwd-on`, then `run.sh media`. Ask whether the other phone hears beeps. Then
   run `run.sh rec-mic` and check whether it captured the other phone's voice. Always finish
   with `run.sh fwd-off`.
5. Run `run.sh speaker` with the speakerphone on, as the acoustic fallback.
6. Hang up with `adb shell input keyevent KEYCODE_ENDCALL` to check call control.

Send the printed output of each step (no recordings needed). That decides the Phase 2
method for this phone.

## Sources

The full research notes, with links to AOSP, scrcpy and vendor configuration sources, are kept
in the session record. Key references:

- AOSP audio policy permission checks: `frameworks/av/services/audiopolicy/service/AudioPolicyInterfaceImpl.cpp`
- Shell permissions: `frameworks/base/packages/Shell/AndroidManifest.xml`
- In-call music routing: `frameworks/av/services/audiopolicy/managerdefault/AudioPolicyManager.cpp`
- scrcpy voice-call capture: `server/src/main/java/com/genymobile/scrcpy/audio/AudioDirectCapture.java` (v3.2, PR #5870)
- Wireless debugging protocol: `packages/modules/adb/docs/dev/adb_wifi.md`
- Note 10+ mixer paths: LineageOS `android_device_samsung_d2s/configs/audio/mixer_paths.xml`
