# PortHop for Windows

Copies photos, videos and files between an iPhone, iPad or Android device and a Windows PC over USB. It is the Windows edition of the Mac app in this repository and does the same things.

It looks like a Windows 11 app: `renderer/fluent.css` lays Windows' Fluent design over the base styles (`renderer/style.css`, `renderer/theme.css`): Segoe UI Variable, Windows' own Segoe Fluent Icons font (Segoe MDL2 Assets on Windows 10), 4 px controls and 8 px cards with hairline edges, the user's Windows accent colour and Mica on Windows 11. Where the icon font isn't installed (on a Mac, while developing) the drawn Material Symbols icons stand in (Apache 2.0, `renderer/icons-LICENSE.txt`), and Roboto Flex stands in for Segoe UI (SIL Open Font Licence, `renderer/fonts/OFL.txt`). Animations only move, scale or fade, so they keep up with 120 Hz screens.

STATUS: built and tested on a Mac against simulated devices. It has NOT yet been run on a real Windows PC. Treat the first run as a test.

## Before the first run (Windows 10 or 11, 64-bit)

1. For iPhone or iPad: install **Apple Devices** from the Microsoft Store (or iTunes). It provides the driver Windows needs to talk to an iPhone. Without it the phone never appears.
2. Unzip the whole **PortHop** folder somewhere, for example your Desktop. Do not run it from inside the zip.
3. Open **PortHop.exe**. Windows may show "Windows protected your PC" because the app is not signed: choose More info, then Run anyway.
4. Plug in the device, unlock it, and tap **Trust** (iPhone) or **Allow** (Android).

For Android: on the phone turn on USB debugging (Settings > About phone > tap Build number seven times, then Settings > Developer options > USB debugging). In the app click **Set Up Android Support** once; it downloads Google's connection tool (adb) from Google, because Google does not allow that tool to be shipped inside other apps.

## What it does

The main screen, Shores, shows your phone's photo groups on the left and places to copy them on the right (Pictures, each drive, folders used before). Drag a group across, or click a place and pick a group. Click a group to filter it, pick months on its timeline and copy just some items. Type a request into Ask PortHop at the top (Ctrl+K), such as "hidden videos from 2024 to my D drive".


- iPhone and iPad: every album including Hidden, and People named in the Photos app; sort by size, name, date, video length and more, filters and search, export all or selected items to a folder or an external drive. Exporting again into the same folder skips what is already there. Nothing is ever overwritten and nothing on the device is changed.
- Copy options: edited versions, HEIC to JPEG (with Microsoft's free HEIF Image Extensions), folder and file-name patterns, remove location from the copies (no re-encoding), and a copy report (CSV) of what was and wasn't copied.
- When a copy, backup, install or download doesn't get through, PortHop shows numbered steps and a button to try again or carry on with what is left; it waits until the same device is back. A drive that was pulled out or is full is named as such, and the rest can go to another folder.
- Before copying, the sheet says how many items are in the folder already and how many are new. *Not Copied Yet* shows only what isn't on this PC or a connected drive. *See What Was Copied* opens the last summary again, where *Undo This Copy…* moves just those files to the Recycle Bin and *Eject* says when a drive is safe to unplug.
- Closing the window while something is running asks first; the taskbar shows how far it is.
- Saved hops, which can run by themselves whenever that phone is plugged in and post a Windows notification when done.
- If Apple's iPhone driver isn't running, the start screen says so and opens the Apple Devices page in the Microsoft Store.
- Send files into apps that share a folder (video players, readers), make folders, copy their files back; search a folder, open a file to look at it, and carry on a transfer you stopped.
- Backups: a standard full device backup into a folder or drive of your choice, and Restore to put one back onto a device (asks for a typed confirmation first; not yet verified on a real device).
- Backups can run by themselves once a day when the phone is plugged in.
- From your backup: Messages, WhatsApp, Contacts, Notes (full text), Calendar, Call Log, Safari, Photos & Videos, Voice Memos, and every file in the backup. Works with password-protected backups; the password is never saved. Each list saves as a spreadsheet (CSV) file; contacts also as vCard, calendars as .ics, chats as web pages or PDF.
- Device overview: battery, charge cycles, health, storage, identifiers, Restart and Sleep.
- Android: browse shared storage, photo albums from the phone's media index, copy both ways, device overview, and Wi-Fi with Wireless debugging (Android 11 and later).
- Command line: `porthop.cmd devices | groups | copy <group> <folder> | backup <folder>`, the same engine for scripts (`porthop.cmd help`).
- Phone tools (device menu or device screen): the Android phone's screen live, with screenshots, recording, taps and swipes; apps installed, with Install and Remove (.ipa signed for that iPhone, or .apk); an iPhone's music and ringtones copied out or sent to an Android phone, and *Make a Ringtone…* (.m4r); the Spyware Check (published spyware indicators against the newest iPhone backup, or an Android phone live); and *Save Phone Report…* (PDF). An iPhone's screen can only be shown on a Mac.
- With an iPhone and an Android phone plugged in together, drop a group on the Android phone to send it straight across (into DCIM ▸ PortHop). After copying folders off an Android phone, *Remove from Phone…* removes only files whose copy matches.
- Backups over Wi-Fi once a day, after turning on the iPhone's *Show this iPhone when on Wi-Fi* setting.
- Command line: also `porthop.cmd music <folder> | apps | indicators | check`. An encrypted backup's password is asked for without showing it, or read from the first line piped in.
- Updates: ⋯ ▸ Check for updates (also weekly by itself unless turned off). *Install and Restart* downloads the update, checks its signature, and installs it (the installer version runs the new installer; the zip version updates its own folder).

- Vault (device menu or ⋯ ▸ Vault…): every photo and video from iPhones and Android phones on an external drive, each file stored once (named by its SHA-256), every backup a dated snapshot, photos deleted on the phone kept and marked. Windows drives can't clone files, so the vault is browsed in PortHop itself; *Check the vault* re-reads files and reports damage; copy any stretch back out to a folder. The same layout as the Mac app writes, so one drive works with both.
- Android tune-up (device menu): measures late frames, memory and running programs, switches off ad and extra apps from a brand profile (Xiaomi, Redmi and POCO for now) for the phone's user only, writes every change to an undo journal first, measures again, and *Undo all* puts everything back.
- Safe to Wipe (Wipe Check in the pane, free): before selling or resetting a phone, lists the apps whose codes, chats, wallets or bank registrations would be lost, with the steps to move each to an iPhone or an Android phone, then shows what the new phone is still missing. It never erases a phone.
- PortHop Pro (⋯ ▸ PortHop Pro…): the vault backups, switching apps off, hops on plug-in, chat export, screen recording and copy reports. ₹999 in India or US$19 elsewhere, once, with a year of updates; keys are checked offline. Restoring from a vault, measuring and undoing a tune-up stay free. *Copy diagnostics* (⋯ menu) copies the version, Windows, the phone's model and the last problem for a support message, with nothing personal.
- Command line: `porthop.cmd vault <drive>`, `vault status | verify | export`, and `porthop.cmd licence [key]`.

Nothing on Windows has been tried on a real PC yet: see "Not tested yet" in the main README for every phone, system and feature still to be checked on real hardware.

## Not included

WhatsApp transfer between phones.

## Known unknowns on Windows

- The iPhone tools are libimobiledevice 1.4.0 (the same version as the Mac app), compiled from the official source on a Mac. They have not yet been run on Windows.
- The file-copy helper (`afcclient.exe`) and the app helper (`applist.exe`: app list, install, remove, Wi-Fi setting) were written for this app, because the official file-copy tool cannot be driven by another program on Windows. They have not been run on Windows or against a real device.
- The live Android screen and ringtones use Chromium's built-in H.264 decoder and AAC encoder (WebCodecs). On Windows the AAC encoder comes from Windows itself (Media Foundation); checked on a Mac only.

## Building it yourself (on a Mac)

```
npm install
python3 fetch-tools.py      # compiles libimobiledevice 1.4.0 and the two helpers for Windows (needs zig)
npm test                    # engine tests against simulated devices
npm run package             # writes dist/PortHop-Windows.zip
node --import ./tools/js-extension-hook.mjs tools/make-theme.mjs   # only after changing the theme colours or shapes
node tools/fetch-icons.mjs  # only after changing which icons the app uses
```

Bundled third-party tools and their licences are listed in `resources/tools/VERSIONS.txt` and `resources/tools/licenses`.
