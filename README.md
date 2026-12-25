<img src="screenshots/icon.png" width="128" alt="PortHop icon">

# PortHop

Copies photos, videos and files between an iPhone, iPad or Android device and a Mac (or a Windows PC, see `windows/`) over USB, to a folder or an external drive. Standalone: the device tools it needs are bundled inside the app.

![PortHop on a Mac: your phone's photo groups on the left, places to copy them on the right](screenshots/1-shores.png)

Both apps follow the system's light or dark mode live, or can be fixed to either in the ⋯ menu (Appearance). On macOS 26 and later the Mac app uses Liquid Glass the way Apple's own apps do: the toolbar, buttons, the Ask panel and floating bars are glass, and content sits on quiet system surfaces. Older macOS versions get the same layout with solid surfaces. Its icons are Apple's own SF Symbols on light-catching tiles, with SF Symbols 7's gradient shading on macOS 26.

## Use it

1. Open **PortHop** (it is copied into Applications by `./build.sh --install`).
2. Plug in the iPhone, iPad or Android device, unlock it and tap **Trust** (**Allow** on Android). It appears by itself. With two devices plugged in, switch between them from the device menu at the top left.
3. **Shores** is the main screen: the device's photo groups on the left (Hidden, Library, Videos, Screenshots, your albums), places to copy them on the right (Pictures, each external drive, folders used before). Drag a group onto a place, or click a place and pick a group. The copy then hops across the middle.
4. Click a group to look inside: filter, search, sort (date, size, video length, name, resolution, kind), drag across its month-by-month timeline to pick a stretch of time, select items, and copy just those.
5. Or type what you want into **Ask PortHop** at the top (⌘K), for example "hidden videos from 2024 over 100 MB to T7".

Copying again into the same folder is safe: files with the same name and exact size are recognised and skipped, and nothing is ever overwritten. The summary shows what was copied, what was already there and anything that couldn't be copied.

- The copy sheet says how many items are in the folder already and how many are new before anything starts.
- **Not Copied Yet**, inside a group, shows only what isn't on this Mac or a connected drive yet.
- **See What Was Copied** on Shores opens the last summary again. *Undo This Copy…* moves just the files that copy made to the Trash; files that were there before, or changed since, stay.
- **Eject** in the summary and in a drive's menu says when it is safe to unplug.
- A saved hop can be renamed or pointed at another folder from its **…** menu.
- Closing the window or quitting while something is running asks first, and the Dock icon shows how far it is.

| | |
|---|---|
| ![A copy hopping to a folder](screenshots/2-hopping.png) | ![Inside a group, with its timeline](screenshots/3-group.png) |
| ![Ask PortHop understanding a request](screenshots/4-ask.png) | ![Backups, and what can be read from them](screenshots/5-backups.png) |

## Copy options

- **Edited versions:** turn on *Copy edited versions* to get photos and videos as edited in the Photos app (the edit iOS keeps on the device); anything without an edit comes out as the original.
- **iCloud-only items:** before copying, PortHop says how many items are stored only in iCloud ("Optimise Storage"), since those can't be copied over USB.
- **Folder patterns:** besides one folder, by month or by device folder, *Custom pattern* arranges copies with `{year} {month} {monthName} {day} {hour} {minute} {second} {album} {folder} {device} {kind} {name}`, e.g. `{album}/{year}/{month} {monthName}`.
- **File names:** *File names* renames the copies with the same tokens, e.g. `{year}-{month}-{day} {hour}.{minute}.{second}`, so photos from several phones sort by time and never clash. Shots taken in the same second get (2), (3)…
- **People:** people you have named in the Photos app (from its own face recognition) appear as groups under *People*, and Ask PortHop understands them: "videos of Mum from 2024 to T7".
- **Remove location:** *Remove location from the copies* wipes the GPS position from photos (JPEG, HEIC, DNG) and videos (MOV, MP4) as they land. It edits the metadata in place, so nothing is re-encoded and the picture and sound are untouched.
- **Copy report:** every copy writes `PortHop Reports/<date> <group>.csv` in the destination: what was copied (and its new name), what couldn't be and why (including items only in iCloud). Items already there are counted, not listed, so repeat hops stay small. Turn it off under *More options*.
- **One-click hops:** save a copy of a whole group to a folder as a hop. It shows on the home screen, and running it again copies only what's new.
- **Hops that run by themselves:** a saved hop can *Run by itself when this iPhone is plugged in*. It runs once each time that phone connects (never for another phone), copies only what's new and posts a notification when done.
- **HEIC to JPEG** works on both editions; on Windows it uses Microsoft's free *HEIF Image Extensions*.
- **Chats as web pages:** in Messages and WhatsApp, *Save as Web Page* writes the conversation as a page any browser opens, with the photos, videos and files that are in the backup copied next to it.
- **Android albums:** Android phones also show their photo folders from the phone's media index (Camera, Screenshots, WhatsApp Images…) with counts and sizes.

## External drives

Any drive the Mac can write to works (APFS, Mac OS Extended, exFAT, FAT32): pen drives, SSDs, hard disks. They show up as one-click destinations. FAT32 cannot hold files over 4 GB; the app warns before copying. NTFS drives are read-only on macOS and are shown as such.

## When something goes wrong

A copy, backup, install or download that doesn't get through shows what happened, numbered steps to put it right, and a button that does it again: *Try Again*, *Carry On Copying* (only what is left is copied) or *Copy Those Again*. If the device was unplugged, the button waits until that same device is back. If the drive was pulled out or is full, PortHop says so, and carries on once it is back or copies the rest to another folder. A transfer in Files or Music that you stop can be taken up again with *Carry On*. Nothing appears after plugging in? *Plugged in, but nothing happens?* on the first screen has the steps.

## Device details

Click the device card on Shores, or open the device menu at the top left, for battery health and charge cycles, storage, device identifiers with Copy All, and Restart and Sleep. Screen transitions can be turned off in the settings menu (top right) or under View ▸ Animated Screen Transitions.

Hidden items appear only in **Hidden**, never in Screenshots, Favorites or other albums, matching the Photos app.

## Phone tools

The device menu (top left) and the device screen also open these:

- **Screen:** the phone's screen, live, with Screenshot and Record (saved in Pictures ▸ PortHop and Movies ▸ PortHop). An iPhone shows over USB the same way QuickTime Player shows it, with nothing installed on the iPhone (macOS asks once for camera permission, because it treats an iPhone's screen like a camera). An Android phone streams its screen through adb, and clicks and drags on the picture are sent to the phone as taps and swipes, with Back, Home and Recents buttons.
- **Apps:** the apps you installed, with their size and version; *Install App…* and *Remove…*. An iPhone installs `.ipa` files signed for that iPhone (your own builds, ad-hoc and company apps; App Store apps can't be installed this way). Android installs `.apk` files.
- **Music & Ringtones (iPhone):** songs synced from a computer or bought in the iTunes Store, and ringtones, copied into Artist ▸ Album folders, or sent straight to an Android phone plugged in at the same time. Apple Music downloads and songs that are only in the cloud are listed but not copied (they can't be played elsewhere). *Make a Ringtone…* turns up to 40 seconds of any song or sound file into an `.m4r` ringtone; Finder puts it on an iPhone, and on an Android phone it lands in Ringtones.
- **Spyware Check:** compares the phone with the spyware indicators that Amnesty International, Citizen Lab and others publish (the Mobile Verification Toolkit's public index, downloaded only when you click, or a `.stix2` file someone sends you). An iPhone is checked through its newest backup, so nothing on it is touched: Safari history, tabs and bookmarks, Messages and who sent them, WhatsApp, websites that apps loaded, which programs used the network, iMessage lookups, installed apps, configuration profiles and every file in the backup. An encrypted backup includes more. An Android phone is checked live: installed apps, programs running now, and which apps can read the screen, read notifications, administer the device or install other apps. Results save as a PDF. A match is a reason to get expert help (Amnesty's Security Lab, Access Now's helpline), not proof; no match is not a guarantee.
- **Phone report:** *Save Phone Report…* on the device screen makes a one-page PDF (model, storage, software, battery health and charge cycles), for a buyer or a repair shop. Whether parts are genuine is shown only on the iPhone itself (Settings ▸ General ▸ About ▸ Parts and Service History).

**An iPhone and an Android phone at once:** with both plugged in, the Android phone appears under *Hop them to* on Shores. Drop a group on it and the photos and videos go into the phone's DCIM ▸ PortHop ▸ <group> folder (HEIC converted to JPEG unless you untick it), where its Gallery and Google Photos find them. Items already there are skipped.

**Removing what was copied:** the copy sheet can *Remove from the iPhone after copying*. When the copy is done PortHop asks once more, then removes only items whose copy in the folder is complete, through the same camera route Image Capture uses, so the Photos library on the iPhone stays correct (Live Photos and edited items only when their video or edit was copied too; Hidden and iCloud-only items stay). If the iPhone is locked, PortHop says so and carries on once it is unlocked; if something stops it, *Try Again* continues with what is left. After copying folders from an Android phone, *Remove from Phone…* does the same, file by file, only where the copy on the Mac has the same size.

These have been tested against simulated phones only, except removing copied items from an iPhone, which has worked on a real one.

## Sending files to the device

**Files** (Android storage, an app's shared folder, an iPhone's media area) sorts by name, size, date or kind from the menu above the list or by clicking a column heading; folders stay on top. *Search this folder* narrows the list, and *Open* shows a file without saving it anywhere first. Android photos and videos open there.

Shores lists apps that share a folder (for example video players and document readers) under "Send files to apps". Open one to drag files in from Finder, create folders, or copy its files back to the Mac. Files dropped from Finder onto the device's side of Shores go to an app of your choice. Existing files are never overwritten. Photos cannot be added to the Photos library this way; iOS does not allow it over this connection.

## Android (beta)

With an Android phone or tablet plugged in, the app shows its shared storage (Camera, Pictures, Download, Movies and the rest): copy files and folders to the Mac, drag files in from Finder, make folders. Nothing is overwritten in either direction. Overview shows battery, storage and device details, with Restart and Sleep.

Two things are needed:

- On the phone: turn on **USB debugging** (Settings ▸ About phone ▸ tap Build number seven times, then Settings ▸ Developer options ▸ USB debugging) and tap **Allow** when the Mac is first connected.
- On the Mac: Google's `adb`. Its licence does not allow it to be shipped inside another app, so *Set Up Android Support* downloads it from Google on request and checks Google's signature before using it (it lands in `~/Library/Application Support/PortHop/android/`). `brew install android-platform-tools` works too.

**Over Wi-Fi:** on Android 11 and later, *Connect an Android Phone over Wi-Fi…* pairs with the code from the phone's *Wireless debugging* screen (once), then connects; the phone then appears just like a plugged-in one.

Tested against a simulated phone only; not yet verified on a real Android device.

## Backups (beta)

A device whose photo library can't be read (locked, busy, or a broken screen) still opens, straight on Backups: backups, device details and files don't need the library. See `docs/FAQ.md` for backing up a device with a broken screen.

**Backups** makes a standard full device backup (the format Finder uses) into a folder or external drive of your choice; later runs only copy changes. *Back up when plugged in, once a day* runs it by itself when the phone connects and has no backup from the last 20 hours (iOS asks for the passcode on the phone to start a backup). *Also back up over Wi-Fi, once a day* turns on the iPhone's own *Show this iPhone when on Wi-Fi* setting (while it's plugged in) and from then on, while PortHop is open, backs up an iPhone that was backed up here before whenever it's on the same Wi-Fi without the cable. *Keep earlier versions* keeps the previous backup as a dated snapshot before each new one: on APFS drives it is a clone, so it takes almost no extra space; the newest 7 are kept and can be restored like any backup. **Restore…** on a backup puts it back onto the connected device, replacing its settings and app data; it needs Find My turned off and asks for a typed confirmation first. A full backup, a dropped cable part-way and the backup check have been tried on a real iPad (iPadOS 27.2.1, about 50,000 files); restore has not been tried on a real device yet.

Each backup in the list shows its size, and its bin button moves it to the Trash after asking.

The Backups screen is built for bad days:
- **It carries on by itself.** If the cable drops, the device restarts or its screen locks part-way, the backup waits up to 15 minutes for it to come back and continues from where it stopped (the files already received are kept). The Mac is kept awake while it runs.
- **It shows what is happening:** the data flowing from the device to the Mac, a percentage, the step it is on, how much is saved, the speed and the time so far, and a clear *Waiting for the iPad to reconnect* when the cable drops.
- **Passwords and Health.** It shows whether the device's backups include saved passwords, Wi-Fi and Health (only backups with a password do) and turns that on: you choose the backup password in PortHop, then type the device's own passcode on the device. *Screen hard to see? Show it here* opens the device's screen in PortHop.
- **The cable.** It says when the device is connected at slow USB 2 speed and that a USB-C data cable is much faster.
- **A check of every backup.** When a backup finishes, PortHop checks that it completed and that every file it lists is on disk, then says what is in it: apps, photos, messages, WhatsApp messages, contacts, notes, voice memos, files, and whether passwords and Health are included. A password-protected backup is looked inside once you enter its password.
- **Before you erase or replace it:** a short checklist (a backup from today, checked complete, passwords included) and what a backup never holds (anything that lives only in iCloud).
- **Finder's backups.** *Use the folder Finder backs up to* shows and updates the same backups Finder makes, once PortHop has Full Disk Access (macOS asks for it in System Settings).

## Reading a backup (beta)

**From your backup** in the sidebar reads the newest backup in the backup folder without changing it: Messages and WhatsApp conversations, Contacts, Notes (the full text, decoded from Notes' compressed format; locked notes show their preview), Calendar, Safari bookmarks and history, Photos & Videos from the camera roll (useful when the phone itself is gone), Voice Memos, and every file in the backup (Backup Files), which can be copied out under its real name. Each list can be searched and saved as a spreadsheet (CSV) file; contacts also save as a vCard (.vcf) and calendars as an .ics file, which Contacts, Outlook, Gmail and Google Calendar import. Chats save as a web page, a paginated PDF, or every chat at once with an index page.

Password-protected (encrypted) backups are supported: the app asks for the backup password, uses it in memory only and never saves it. Decrypted working copies go to a temporary folder that is removed when the app quits. Apple only puts the call log in encrypted backups, so Call Log is empty for plain ones. Photos and attachments inside conversations are shown as a placeholder. Tested against a simulated backup with invented data only; not yet verified on a real one.

## Vault

**Vault** (device menu, or ⋯ ▸ *Vault…*) keeps every photo and video from your phones on an external drive, like Time Machine for your camera roll. Choose the drive once; each *Back Up Now* (or each plug-in, with *Back up … by itself when plugged in*) copies only what the vault doesn't have yet.

- **Each file once:** files are stored in `PortHop Vault/objects`, named by their SHA-256. A photo that is already there, from another phone, a re-download or a copy under another name, is never stored twice. Items the vault already knows are recognised before anything is copied (by the phone's own ID, name, size and change date), so a second backup of the same phone copies nothing.
- **Snapshots:** every backup is a dated snapshot listing what was on the phone then. Photos you delete on the phone stay in the vault, marked *deleted on the phone*.
- **Originals, exactly:** iPhone originals are kept as they are on the phone, with the rendered edit of an edited photo and the video of a Live Photo beside them; slo-mo and cinematic videos are kept as recorded. HEIC stays HEIC. Android phones' photos and videos (from the phone's media index, including WhatsApp and screenshots) go into the same vault.
- **Browse in Finder:** on an APFS drive, `PortHop Vault/Browse/<phone>/<year>/<month>` shows everything as normal files that take no extra space (APFS clones). *In the Browse folder, show HEIC photos as JPEG* makes JPEG copies there instead (these do take space); the vault keeps the originals. exFAT drives, and Windows, can't clone files, so there you browse the vault in PortHop itself; PortHop never formats a drive.
- **Look back and restore:** pick a snapshot (or *Everything kept*) to see its photos by month, then copy any of them, or a whole stretch, out to a folder in year and month folders. Nothing is overwritten, and *Remove location* wipes the GPS position from the copies only.
- **Check the Vault:** re-reads 2% of all files plus every file in each phone's latest snapshot and reports any that changed or went missing.
- **Crash-safe:** files arrive in `tmp/` and move into the vault only once complete and hashed; a stopped or interrupted backup leaves nothing half-written, and the next run carries on.
- **One drive, both computers:** the Mac and Windows apps write the same layout, so a vault started on one continues on the other.

Putting photos back on the phone is not supported: iOS doesn't let a computer return photos to the Photos library as they were. Copy them out to a folder instead, then import them however you like.

## Safe to Wipe

**Safe to Wipe** (*Wipe Check* in the sidebar, free) is for the day you sell, trade in or reset a phone.

1. **Connect the old phone.** PortHop reads which apps are on it and lists the ones that keep something only there: authenticator codes, chats, crypto wallets, password managers, notes and recordings, then bank, UPI and ID apps that have to be registered again. It also checks how many photos are not in your Vault, whether there is a finished backup, and whether Find My is on.
2. **Work through the list.** Each app comes with the steps for the phone you're moving to (iPhone or Android, either way round), with a link to the maker's own help page where there is one. Tick each off as you move it. The list is kept between visits and can be saved as a PDF.
3. **Connect the new phone.** The list shows which of those apps aren't on it yet.
4. **The last steps** cover what the next owner needs: signing out so the phone isn't locked to you, the SIM, and where the erase button is.

PortHop can't see inside other apps, so a tick means you moved it, not that PortHop checked. It never erases a phone, and no list can know every app: look through the phone once more before you wipe it. Everything runs offline; the list stays on this computer and holds the phones' names, their app names and counts, not your messages, codes or account addresses.

What PortHop knows about each app is in `wipecheck/apps.json`, shared by both editions. Corrections are welcome: apps change their steps.

## Android tune-up

**Tune-up** (device menu, Android phones) makes budget phones feel quicker without rooting them, and can always be undone.

1. **Measure:** PortHop scrolls the home screen and Settings ten times each and reads how many frames were late (`dumpsys gfxinfo`), then free memory, running programs, and battery level and temperature. It takes about a minute; don't touch the phone.
2. **Choose:** a brand profile (`profiles/*.json`; Xiaomi, Redmi and POCO with HyperOS or MIUI for now) lists preinstalled ad, analytics and extra apps, plus shorter animations. Nothing changes until you choose *Switch Off*. Every entry says what it is and how risky it is. Nothing on the list has been checked on a real phone yet, so nothing is ticked for you. Apps are switched off for your user (`pm disable-user`), or, if you tick it, removed for your user only (`pm uninstall -k --user 0`). Nothing is uninstalled from the system.
3. **Journal:** every change is written to an undo journal (`~/Library/Application Support/PortHop/tuneups/<phone>/`, on Windows `%LOCALAPPDATA%\PortHop\tuneups\<phone>\`) before it is made. *Undo All* puts everything back, newest change first.
4. **Measure again:** the before-and-after appears on the screen and in the phone report (*Save Phone Report…*) as a *Tune-up report*.

PortHop never touches the system interface, phone calls, Google Play services or the Play Store, package installers, Settings, security and permission apps, or the launcher and keyboard you're using, whatever a profile says. It refuses to switch anything off below 30% battery. Ad switches that only the phone's own settings can change are listed as a checklist. On Xiaomi phones, measuring needs *USB debugging (Security settings)* in Developer options (it needs a Mi account); PortHop says so when it's off.

## PortHop Pro

Everything about safety and your own data stays free: copying, albums and search, the spyware check, Safe to Wipe, the phone report, browsing, checking and restoring a vault, measuring a phone, and undoing a tune-up. **PortHop Pro** adds:

- backing up into the Vault;
- switching apps off in the tune-up;
- saved hops that run by themselves when the phone is plugged in;
- saving chats as web pages and PDF;
- screen recording (the live view and screenshots stay free);
- copy reports.

Pro costs ₹999 in India or US$19 elsewhere, paid once, with a year of updates: Pro stays on in every version released in that year, and earlier versions keep it after. Keys are checked offline against a public key built into the app, so nothing is sent anywhere, and one key is for up to two of your computers. Enter a key on ⋯ ▸ *PortHop Pro…*, or with `porthop licence <key>`. The store isn't open yet; this section will link to it when it is.

PortHop is open source (MIT): Pro pays for signed builds, updates and support, and the licence check isn't copy protection.

## Not tested yet

PortHop has been tried on real hardware only with an iPhone 15 Pro Max on iOS 27.2, connected to an Apple Silicon Mac with macOS 27.2: copying photos and videos, removing copied videos from the iPhone, and reading the library. Everything below has run only against the simulated phones in `Tests/`:

- **Phones:**
  - every other iPhone, and every iPad;
  - iOS versions other than 27.2;
  - every Android phone and Android version, including Xiaomi, Redmi and POCO phones with HyperOS or MIUI, which the tune-up profile is for.
- **Computers:**
  - Intel Macs;
  - macOS 13, 14, 15 and 26;
  - Windows 10 and Windows 11 on a real PC (the Windows app was built and tested on a Mac).
- **Features:**
  - the Vault, including the APFS Browse folder and exFAT drives;
  - the tune-up;
  - Safe to Wipe: the app list, Find My state and account count from a real phone, and each app's steps carried out from start to finish;
  - PortHop Pro keys bought through a store;
  - restoring a backup;
  - turning on backup passwords from PortHop on a real device;
  - reading backups;
  - the phone's screen;
  - app installs;
  - music and ringtones;
  - removing copied files from an Android phone;
  - Wi-Fi backups;
  - updates that install themselves;
  - the command line on Windows;
  - the Windows look on a real PC (Segoe Fluent Icons, Mica and the accent colour can't be shown from a Mac);
  - the spyware check on a real phone.

Each of these is listed here until someone has tried it on a real device.

## What it does not do (yet)

- Live Photos export as the still image unless **Include Live Photo videos** is on. Copying them again with it on adds the missing videos.
- Originals stored only in iCloud are reported as not copied.
- Wi-Fi: phones on the same Wi-Fi can be included from the ⋯ menu (*Also find phones on Wi-Fi*). It is off by default because reading a whole library over Wi-Fi is much slower than USB.

## Windows edition

`windows/` holds a Windows edition with the same features and the same Shores layout, dressed as a Windows 11 app: Segoe UI Variable, Windows' own Segoe Fluent Icons (the font that ships with Windows; drawn icons stand in where it isn't installed), 4 px controls and 8 px cards with hairline edges, your Windows accent colour, and Mica behind the window on Windows 11 (an Electron app, so it can be built and tested from a Mac). The Mac edition uses Apple's SF Symbols the way Apple's own apps do. On both, animations only move, scale or fade, so they run at the screen's full rate, 120 Hz on ProMotion and 120 Hz monitors. See `windows/README.md`. It has been tested against simulated devices only, not yet on a real Windows PC.

![PortHop for Windows](screenshots/7-windows-shores.png)

## Command line

`porthop` drives the same engine from Terminal, for scripts and automation: `porthop devices`, `porthop groups`, `porthop copy <group> <folder> [--pattern …] [--names …] [--heic-to-jpeg] [--edited] [--live] [--no-location] [--json]`, `porthop backup <folder> [--wait]` (carries on by itself if the cable drops; `--wait` waits for a device to be unlocked and trusted, for a broken screen), `porthop verify <backup folder>` (did it finish, is anything missing, what's in it), `porthop pair` (checks or asks for Trust), `porthop music <folder>`, `porthop apps`, `porthop indicators [file.stix2]` `porthop check <backup folder>` (or `porthop check` for a connected Android phone; exit code 1 when something matches), `porthop vault <drive>` (back up the connected phone into the vault; Pro), `porthop vault status|verify <drive>`, `porthop vault export <drive> <folder> [--from 2024-01-01] [--to 2024-12-31] [--album …] [--no-location]` and `porthop licence [key]`. For an encrypted backup it asks for the password without showing it, or reads the first line piped in, so the password never has to be on the command line, where other programs could see it. A copy run again copies only what's new, and the exit code says whether everything made it. On the Mac it lives at `PortHop.app/Contents/Helpers/porthop` (⋯ ▸ *Command-Line Tool…* shows how to link it into your path); on Windows it is `porthop.cmd` next to `PortHop.exe`.

## Updates

⋯ ▸ *Check for Updates…* asks GitHub for the latest PortHop release. When it is newer, *Install and Restart* downloads it, checks it against the publisher's Ed25519 signature (the public half of the key is built into the app, so a tampered or corrupted download is never installed), replaces the app and reopens it; *Release Page* opens the download page instead. By default PortHop checks by itself at most once a week; the request carries nothing about you or your devices, and ⋯ ▸ *Check for Updates Weekly* turns it off.

## iOS compatibility

The app reads the device's internal `PhotoData/Photos.sqlite`, which Apple does not document and can change in any release. The tables and columns are checked before use: optional ones degrade with a visible warning, and a missing required one stops with a clear message instead of wrong results. Verified on iOS 27.2 (iPhone 15 Pro Max).

## Build and test

- `./build.sh` builds and ad-hoc signs the app. Add `--install` to also copy it into Applications. It needs only Xcode (or its command-line tools): the iPhone tools inside the app are built from their official source by `build_tools.py` (about a minute and a half the first time, cached afterwards). The app, `porthop` and the tools are universal: each is compiled for Apple Silicon and for Intel, then joined into one program.
- `Tests/run_tests.sh` runs the export engine against a simulated iPhone; no real device is touched.
- The environment variables used for automated UI checks only work in builds compiled with `-D UITEST`; normal builds ignore them.

Runs on Apple Silicon and Intel Macs with macOS 13 or later. Not notarized: on another Mac, right-click → Open the first time.

PortHop is released under the MIT licence (see `LICENSE`). The bundled open-source tools keep their own licences (GPL, LGPL, Apache); each app carries them, with a `SOURCES.txt` naming the exact source used.

## Signing, notarizing and the Windows installer

- `distribution/sign_and_notarize.sh` signs the Mac app with a Developer ID, sends it to Apple for notarization and staples the result, so it opens on any Mac without the "unidentified developer" warning. It needs a paid Apple Developer account; the script lists the one-time setup.
- `windows/installer/PortHop.iss` turns the Windows build into `PortHop-Setup.exe` (Start menu entry, uninstaller, no admin rights needed). Build it on Windows with the free Inno Setup 6.
- Neither has been run yet: they need an Apple Developer ID and a Windows PC.

## Working on the code

- `swift build` (or opening this folder in Xcode) builds and indexes the Mac app incrementally; `./build.sh` still makes the finished `PortHop.app`.
- `Tests/golden` holds test cases shared by both editions (Ask PortHop requests, folder and file-name patterns, update versions, Safe to Wipe lists, failure messages with their steps, what counts as copied already, and small JPEG/HEIC/MOV files for location removal); `Tests/run_tests.sh` and `windows/npm test` both run them, so the Mac and Windows code can't quietly drift apart.
- The Mac sources are split by job: `Models`, `Device`, `Catalog`, `Exporter`, `LocationScrubber`, `Thumbnails`, `Volumes`, `Backup`, `Trouble` (what went wrong and what to do about it), `Ask`, `Updates`, `Spyware`, `ScreenStream`, `Music`, `Apps`, `Cleanup`, `Already` (what a folder holds already, and undoing a copy), `PhoneCamera`, `Vault`, `TuneUp`, `WipeCheck` and `Licence` for the engine (`ManagerPro` and `ProViews` drive the Vault, the tune-up and PortHop Pro, `ManagerWipe` and `WipeViews` Safe to Wipe), `Manager` plus `ManagerHops`, `ManagerDevice`, `ManagerFiles`, `ManagerTools` and `ManagerCare` (quitting safely, undo, eject, what is copied already) for app state, and one file per screen for the interface (`ToolsViews` holds the phone tools). `CLI/main.swift` is the command line. The Windows page is split the same way under `windows/renderer/` (`tools.js` for the phone tools, `h264.js` and `m4a.js` for the screen and ringtones), with `windows/care-main.js`, `windows/tools-main.js` and `windows/pro-main.js` as its main-process side (`renderer/pro.js` for the Vault, the tune-up and Pro; `core/vault.js`, `core/tuneup.js` and `core/licence.js` for their engines; `wipe-main.js`, `renderer/wipe.js` and `core/wipecheck.js` for Safe to Wipe) and `windows/cli.js` as its command line. Brand profiles for the tune-up are in `profiles/`, shared by both apps.
- `Helpers/applist.c` is PortHop's own small iPhone helper (MIT): the app list, installing and removing apps, and the Wi-Fi setting. Both `build_tools.py` and `windows/fetch-tools.py` compile it.

## Publishing a release

`python3 make_release.py` builds everything into `release/`: the Mac app (as a zip, which updates use, and as a disk image for first installs), the Windows app (and its installer, when one was built on Windows), `PortHop-<version>-sources.zip`, and a `.sig` file for each app download. Upload them all to the same GitHub release: the apps install an update only when its signature matches. The signing key's private half is kept in `~/.porthop-release/update-signing-key.pem` (back it up; without it no update can be signed), the public half is `update-key.pub` in this folder, which the builds put into the apps; `python3 make_release.py --key-only` creates it. The GPL and LGPL licences of the bundled tools require their source to be offered from the same place as the apps, and the sources zip is that offer: PortHop's own code plus the exact source of every bundled tool and library.

PortHop Pro licence keys are made with `python3 make_licence.py <buyer's email>` (a year of updates from today, or `--until 2028-01-31`). The signing key is kept in `~/.porthop-release/licence-signing-key.pem`; back it up with the update-signing key. The public half is `licence-key.pub` in this folder, which the builds put into the apps. Pricing, payment providers and signing costs are in `docs/PRO_PLAN.md`; help for USB and Trust problems is in `docs/FAQ.md`.

iPhone, iPad and Mac are trademarks of Apple Inc., and Android is a trademark of Google LLC. PortHop works with these devices; it is not made, sponsored or endorsed by Apple or Google.
