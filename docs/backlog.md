# Backlog

Requests and ideas captured during development, in priority order within each group.

## iOS fidelity (from the iOS 27 review)

- Phone screens need the owner's screenshots from iOS 27.2: the call list, the keypad, the
  in-call screen and a contact card opened from Recents, in light and dark mode. The
  simulator has no Phone app.
- Search as a tab: iOS 26 and later put search in the tab bar (`role="search"` in native
  tabs). The lists still use a pull-down search bar.
- Swipe actions and long-press menus on rows (delete, mark as unread, call back), as in
  Messages and Phone. These need a native list or gesture work, and a device to test on.
- MMS: with it, the "+" and audio buttons of the message field can return.

## Bluetooth link (from the 2026-11-28 investigation)

- Log the link's signal strength on the gateway, so that a timeout at a weak signal can be
  told from one at a strong signal. Then carry the phones for a while, as on the morning of
  2026-11-28, when losses came in bursts while the phones were off the desk (see "What the
  tests showed" in `docs/decisions.md`).
- On the iPhone, try one change at a time for 15 minutes each, while the phone is in use,
  and count drops in the gateway log: restart the iPhone, Wi-Fi off, AirDrop and Handoff
  off, other Bluetooth accessories off, unplugged from the Mac and in another room.
- Compare the 720 ms and 5 s supervision timeouts over a few hours of normal use with the
  gateway's `linkParameters` switch. One night gave too few drops in the quiet hours to
  settle it.
- Run the app on the iPhone Air (iOS 26, a different Bluetooth chip). A stable link there
  points at the iPhone 13 or iOS 27.2.
- Read the iPhone's own Bluetooth log. `xcrun devicectl device sysdiagnose` collects it, but
  it asks the owner to accept a personal-data notice first.
- Carry call audio over Wi-Fi when both phones share a network, and keep Bluetooth for
  control and wake-up. A link that drops once a minute costs a call about 2 s of sound each
  time, however fast the reconnect is. This adds a transport, so it needs the owner's
  decision.
- The iPhone does not notice when the gateway closes the control channel while the link
  stays up: it reopens the channel only after the next link loss. A restart of the gateway
  app does exactly this. On 2026-11-28 the phones then had no session for 38 s, until the
  link dropped by itself. On a link that does not drop, the wait has no end.
- The gateway should end the link of a central that does not finish the handshake.
- Keep the gateway's PSMs across launches of the iPhone app. Today they are in memory only,
  so an app that iOS starts in the background for a call runs GATT discovery before it opens
  the control channel. Measure how much sooner the call would ring before building this.
- Remove the test scaffolding listed in `docs/decisions.md` when the investigation ends.

## Requested by the owner

- Sounds and haptics settings on the iPhone:
  - Ringtone: default to the iPhone's own ringtone (CallKit uses the system ringtone when
    `CXProviderConfiguration.ringtoneSound` is nil). Offer a distinct bundled ringtone for
    second-line calls.
  - Message sound: on/off and a choice of bundled sounds.
  - Vibration for calls follows the iPhone's Sounds & Haptics settings; CallKit offers no
    per-app vibration control. Explain this in Settings.
- Silence the Android phone while the iPhone is connected (needs Do Not Disturb access on
  Android).
- Personal hotspot control from the iPhone.
- Easy, cheap iPhone installation (see `docs/distribution.md`).
