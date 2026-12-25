import Foundation

// When something goes wrong: what it was, what to do about it step by step, and a button that tries again.
// The causes and their steps are the same in the Windows edition (windows/renderer/trouble.js); Tests/golden/trouble.json holds both to it.

struct Trouble: Equatable {
    enum Cause: String, CaseIterable {
        case locked, adb, unplugged, notShowing, iCloudPhotos, findMy, space, phoneSpace, internet, drive, saving, backup, refused, wireless, vaultDamage, screenBusy, camera, connect, tapping, eject, charge, busy, incomplete, password, iCloudOnly, unknown
    }

    let cause: Cause
    /// What went wrong, in the words of whatever failed.
    let why: String
    let title: String
    let steps: [String]

    init(_ cause: Cause, why: String, phone: String) {
        self.cause = cause
        self.why = why
        let words = Self.words(cause)
        func fill(_ s: String) -> String { s.replacingOccurrences(of: "{phone}", with: phone).replacingOccurrences(of: "{computer}", with: "Mac") }
        title = fill(words.title)
        steps = words.steps.map(fill)
    }

    init(_ why: String, phone: String) { self.init(Self.cause(of: why, android: phone == "phone"), why: why, phone: phone) }

    /// Trying the same thing again can't help: the phone or the file doesn't allow it.
    var canRetry: Bool { cause != .refused }

    /// The page of System Settings that fixes it, where there is one.
    var settings: URL? {
        let page = cause == .camera ? "Privacy_Camera" : (cause == .notShowing || cause == .saving ? "Privacy_FilesAndFolders" : nil)
        return page.flatMap { URL(string: "x-apple.systempreferences:com.apple.preference.security?" + $0) }
    }

    /// Finds the cause in a message. The first rule that fits wins, so the more exact ones come first.
    static func cause(of message: String, android: Bool) -> Cause {
        let m = message.lowercased().replacingOccurrences(of: "’", with: "'")
        func has(_ words: String...) -> Bool { words.contains { m.contains($0) } }
        if has("still running", "that is running") { return .busy }
        if has("missing from this copy", "missing from porthop") { return .incomplete }
        if has("protected by a password", "password was not accepted") { return .password }
        if has("only in icloud") { return .iCloudOnly }
        if has("charge the phone") { return .charge }
        if has("find my") { return .findMy }
        if has("not signed for", "cannot be removed", "not a valid", "newer android", "newer version", "not built for", "managed by", "device administrator", "signed by someone else",
               "part of porthop pro", "install from an") { return .refused }
        if has("phone is out of space", "phone is full", "device is full") { return .phoneSpace }
        if has("out of space", "not enough space", "not enough room", "no space", "disk is full", "drive is full") { return .space }
        if has("internet", "download", "server") { return .internet }
        if has("holds the vault", "drive isn't connected", "drive is not connected") { return .drive }
        if has("usb debugging", "adb") { return .adb }
        if has("disconnect", "connection dropped", "didn't come back", "not connected", "interrupted", "unplugged") { return .unplugged }
        if has("backup could not be opened", "backup couldn't be opened", "backup is unfinished") { return .backup }
        if has("locked", "unlock", "passcode", "tap trust", "stopped responding", "didn't answer", "did not answer") { return android ? .adb : .locked }
        if has("not writable", "could not be created", "could not be saved", "could not be written", "couldn't be saved", "could not be made", "couldn't be made", "permission") { return .saving }
        return .unknown
    }

    static func words(_ cause: Cause) -> (title: String, steps: [String]) {
        switch cause {
        case .locked: return ("Unlock the {phone}, then try again", [
            "Wake the {phone} and unlock it with its passcode.",
            "If it asks “Trust This Computer?”, tap Trust and enter the passcode.",
            "Keep the screen on until this finishes."])
        case .adb: return ("Unlock the {phone} and allow this {computer}", [
            "Unlock the {phone}. If it asks “Allow USB debugging?”, tap Allow.",
            "No question on its screen? Unplug the cable, wait a few seconds and plug it back in.",
            "Still nothing? Check that USB debugging is on in Settings › Developer options."])
        case .unplugged: return ("Plug the {phone} back in", [
            "Connect the {phone} straight to this {computer}, not through a hub.",
            "Unlock it, and tap Trust or Allow if it asks.",
            "If it drops out again, use another cable or port."])
        case .notShowing: return ("The {phone} isn't showing its photos to this {computer}", [
            "Unlock the {phone} and leave it on its Home Screen.",
            "Unplug the cable, wait a few seconds and plug it back in. Tap Trust if it asks.",
            "In System Settings › Privacy & Security › Files & Folders, turn on Removable Volumes under PortHop."])
        case .iCloudPhotos: return ("iCloud Photos is on, so the {phone} won't let this {computer} delete", [
            "Your copies are safe. Delete the items on the {phone}: open Photos, tap Select, choose them and tap the bin.",
            "With iCloud Photos on, that also removes them from iCloud and your other Apple devices."])
        case .findMy: return ("Turn off Find My on the {phone}", [
            "On the {phone}, open Settings and tap your name.",
            "Tap Find My, then Find My {phone}, turn it off and enter your Apple Account password.",
            "Try again here. Turn Find My back on when the restore is done."])
        case .space: return ("Make room, then try again", [
            "Free some space on that drive, and empty its Trash.",
            "Or choose another drive or folder with more room."])
        case .phoneSpace: return ("Make room on the {phone}", [
            "On the {phone}, remove apps or videos you don't need.",
            "Then try again here."])
        case .internet: return ("Check the internet connection", [
            "Open any web page to see that this {computer} is online.",
            "Turn off a VPN or firewall that may be in the way.",
            "Then try again. Nothing was changed."])
        case .drive: return ("Connect the drive", [
            "Plug the drive in and wait a few seconds for it to appear.",
            "Using another drive now? Choose its folder instead."])
        case .saving: return ("It couldn't be saved there", [
            "Check that the drive is still connected and has room.",
            "Choose a folder you can change, such as one inside Documents or Pictures.",
            "In System Settings › Privacy & Security › Files & Folders, check that PortHop is allowed."])
        case .backup: return ("The backup needs to be made again", [
            "Open the Backups page and choose Back Up Now. It keeps what is already saved.",
            "When it finishes, come back here and try again."])
        case .wireless: return ("The phone didn't connect", [
            "Put the phone and this {computer} on the same Wi-Fi, with any VPN off.",
            "Keep the phone's Wireless debugging screen open. Its address and code change every time.",
            "Type the address from “IP address & Port” under Connect. The pairing address is a different one."])
        case .vaultDamage: return ("Some files in the vault are damaged or missing", [
            "Connect the phone they came from and back it up again: missing files are copied again.",
            "A damaged file can't be repaired here. If you have another copy of this vault, use that one.",
            "Damage often means the drive is failing. Check it, and copy the vault to another drive soon."])
        case .screenBusy: return ("The {phone}'s screen didn't appear", [
            "Connect the {phone} with a cable and unlock it. Tap Trust if it asks.",
            "Close other apps that may be showing its screen, such as QuickTime Player.",
            "Then try again."])
        case .camera: return ("Let PortHop use the camera", [
            "macOS treats an {phone}'s screen like a camera. No camera is turned on.",
            "Open System Settings › Privacy & Security › Camera and turn on PortHop.",
            "Come back here and try again."])
        case .connect: return ("Plugged in, but nothing happens?", [
            "Use a cable that carries data: some only charge. Plug it straight into this {computer}.",
            "Unlock the {phone} and tap Trust, then enter its passcode. On Android, tap Allow.",
            "If macOS asks to allow the accessory, choose Allow. Missed it? Unplug the cable and plug it back in.",
            "Still nothing? Restart the {phone}, then try another cable or port."])
        case .tapping: return ("The {phone} doesn't let a computer tap and scroll", [
            "On the {phone}, open Settings › Additional settings › Developer options.",
            "Turn on “USB debugging (Security settings)”. Xiaomi phones ask you to sign in first.",
            "Unplug the cable, plug it back in and try again."])
        case .eject: return ("The drive is still in use", [
            "Close any window, photo or document that is open from it.",
            "Wait for copies to it to finish, then try again."])
        case .charge: return ("Charge the {phone} first", [
            "Leave the {phone} plugged in until it has enough charge.",
            "Then try again. Nothing was changed."])
        case .busy: return ("Something else is still running", [
            "Wait for the copy or backup that is running to finish, or stop it.",
            "Then try again."])
        case .incomplete: return ("A part of PortHop is missing", [
            "Download PortHop again from its page on GitHub.",
            "Replace this copy with the new one. Your backups, vault and settings stay."])
        case .password: return ("The backup needs its password", [
            "Type the password that was chosen for backups. It isn't the {phone}'s passcode or an Apple Account password.",
            "Forgotten it? On the {phone}: Settings › General › Transfer or Reset › Reset › Reset All Settings (your data stays), then make a new backup."])
        case .iCloudOnly: return ("Some items are only in iCloud", [
            "On the {phone}: Settings › your name › iCloud › Photos, then choose Download and Keep Originals.",
            "Leave it on Wi-Fi and power until Photos has downloaded them. It needs enough free space for them.",
            "Then try again. No room on the {phone}? Download them from icloud.com/photos instead."])
        case .refused: return ("That isn't possible here", [])
        case .unknown: return ("That didn't work", [
            "Unlock the {phone} and keep it plugged in.",
            "Unplug the cable, wait a few seconds and plug it back in.",
            "Still not working? Restart the {phone}, then try again."])
        }
    }
}
