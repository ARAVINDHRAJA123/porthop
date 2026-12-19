# PortHop: help with USB and Trust

The five problems people hit most when a phone won't show up in PortHop, and what fixes them. When writing for help,
use **Copy Diagnostics** (in the ⋯ menu, or on the PortHop Pro page) and paste the result: it has PortHop's version,
your computer's system, the phone's model and the last problem, and nothing personal.

## 1. The iPhone doesn't appear at all

- Use a cable that carries data. Many charging-only cables (often the ones that came with power banks) don't.
  If Finder (Mac) or the Apple Devices app (Windows) doesn't see the phone either, try another cable or USB port.
- Plug the phone straight into the computer, not through a hub or a monitor's USB port.
- **Windows:** iPhones need Apple's driver. Install **Apple Devices** from the Microsoft Store (or iTunes), then
  unplug and plug the phone in again. PortHop says so on its start screen when the driver is missing.

## 2. "Unlock and allow" never goes away (Trust)

- Unlock the iPhone and keep it unlocked: the **Trust This Computer?** message only appears on an unlocked phone.
  Tap **Trust** and enter the passcode.
- Tapped **Don't Trust** by mistake? On the iPhone: **Settings › General › Transfer or Reset iPhone › Reset ›
  Reset Location & Privacy**, then plug it in again. It asks again.
- A work or school iPhone may block computers altogether (device management). PortHop can't change that.

## 3. Android: the phone isn't found, or says "waiting for Allow"

- Turn on **USB debugging**: **Settings › About phone**, tap **Build number** seven times, then **Settings ›
  System › Developer options › USB debugging**.
- Unlock the phone and tap **Allow** on **Allow USB debugging?** (tick **Always allow from this computer**).
- In the USB notification on the phone, choose **File transfer**.
- **Xiaomi, Redmi and POCO:** also turn on **USB debugging (Security settings)** in Developer options. It needs a
  Mi account signed in on the phone. Without it, the tune-up can't measure (taps and swipes are blocked).

## 4. It worked yesterday; today PortHop sees the phone but can't read it

- Unlock the phone. iPhones lock their photo library while locked, and a phone that locked during a copy stops
  answering until it's unlocked again; PortHop then says what was copied and what wasn't.
- After an iOS update, the phone asks to **Trust** again.
- Restart the phone, then plug it in again. On Windows, also quit and reopen the Apple Devices app once.

## 5. A copy or backup stops part-way

- Keep the phone unlocked and plugged in, and keep the computer awake (PortHop keeps it awake while it works).
- Items stored **only in iCloud** (with **Optimise iPhone Storage** on) can't be copied over USB. PortHop lists
  them in the summary. To copy them, turn on **Download and Keep Originals** in **Settings › Photos** first.
- Running it again is always safe: only what's missing is copied, and nothing is ever overwritten.

---

iPhone, iPad and Mac are trademarks of Apple Inc. Android is a trademark of Google LLC. PortHop works with these
devices; it is not made, sponsored or endorsed by Apple or Google.
