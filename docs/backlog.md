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
