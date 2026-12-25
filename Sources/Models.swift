import Foundation
import AppKit
import SQLite3
import ImageIO
import AVFoundation

// Photos, albums, options and results: the data the rest of the app passes around.

// MARK: - Models

enum Fmt {
    static let date: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()
    static let yearMonth: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM"
        return f
    }()
    static func bytes(_ n: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, n), countStyle: .file)
    }
    static func count(_ n: Int) -> String {
        NumberFormatter.localizedString(from: NSNumber(value: n), number: .decimal)
    }
    static func duration(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        if s >= 3600 { return String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60) }
        return String(format: "%d:%02d", s / 60, s % 60)
    }
    static func eta(_ seconds: Double) -> String {
        if !seconds.isFinite || seconds <= 0 { return "" }
        if seconds < 60 { return "less than a minute left" }
        let m = Int((seconds / 60).rounded())
        if m < 60 { return "about \(m) min left" }
        return "about \(m / 60) h \(m % 60) min left"
    }
}

struct PhotoAsset: Identifiable, Hashable {
    let id: Int64
    let uuid: String
    let directory: String
    let filename: String
    let originalFilename: String
    let fileSize: Int64
    let width: Int
    let height: Int
    let duration: Double
    let isHidden: Bool
    let isFavorite: Bool
    let isTrashed: Bool
    let isVideo: Bool
    let isScreenshot: Bool
    let isSelfie: Bool
    let isLivePhoto: Bool
    let dateCreated: Date?
    let dateText: String
    let searchKey: String
    /// Edited in the Photos app (the edit is a separate rendered file next to the library).
    var isEdited = false
    /// Synced with iCloud Photos and its original is not on the device ("Optimise iPhone Storage").
    var isCloudOnly = false
    /// When exporting the edited version: where the rendered file is on the device, and its size.
    var renderPath: String? = nil
    var renderSize: Int64 = 0
    /// When Photos last changed this item (seconds since 2001; 0 when the database doesn't say). Part of its Vault key.
    var modified: Double = 0

    static func == (a: PhotoAsset, b: PhotoAsset) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    var sortType: Int { isVideo ? 2 : (isLivePhoto ? 1 : 0) }
    var sortDate: Double { dateCreated?.timeIntervalSinceReferenceDate ?? 0 }
    var sortPixels: Int { width * height }

    var remotePath: String {
        if let renderPath { return renderPath }
        let dir = directory.hasPrefix("/") ? String(directory.dropFirst()) : directory
        return "\(dir)/\(filename)"
    }
    /// Next to the original, also when the edited photo is the one being copied.
    var livePhotoVideoRemotePath: String {
        let dir = directory.hasPrefix("/") ? String(directory.dropFirst()) : directory
        return "\(dir)/\((filename as NSString).deletingPathExtension).MOV"
    }
    var fileExtension: String { (filename as NSString).pathExtension.uppercased() }
    var isHEIC: Bool { fileExtension == "HEIC" || fileExtension == "HEIF" }
    var sizeText: String { fileSize > 0 ? Fmt.bytes(fileSize) : "—" }
    var dimensionsText: String { (width > 0 && height > 0) ? "\(width) × \(height)" : "—" }
    var length: Double { isVideo ? max(0, duration) : 0 }
    var durationText: String { length > 0 ? Fmt.duration(length) : "" }
    var kindText: String { isVideo ? "Video" : (isLivePhoto ? "Live Photo" : (isScreenshot ? "Screenshot" : "Photo")) }
    var yearMonthFolder: String { dateCreated.map { Fmt.yearMonth.string(from: $0) } ?? "Unknown Date" }

    /// Where iOS keeps the rendered edit of this photo or video: PhotoData/Mutations/<folder>/<name>/Adjustments/FullSizeRender.*
    var renderCandidates: [String] {
        let dir = directory.hasPrefix("/") ? String(directory.dropFirst()) : directory
        let base = "PhotoData/Mutations/\(dir)/\((filename as NSString).deletingPathExtension)/Adjustments/FullSizeRender"
        return isVideo ? [base + ".mov"] : [base + ".heic", base + ".jpg"]
    }

    /// This photo, pointed at its rendered edit: same record, the edit's file, size and extension.
    func editedVersion(path: String, size: Int64) -> PhotoAsset {
        let ext = (path as NSString).pathExtension
        func renamed(_ n: String) -> String { n.isEmpty ? n : (n as NSString).deletingPathExtension + "." + ext }
        var a = PhotoAsset(id: id, uuid: uuid, directory: directory, filename: renamed(filename), originalFilename: renamed(originalFilename),
                           fileSize: size, width: width, height: height, duration: duration, isHidden: isHidden, isFavorite: isFavorite,
                           isTrashed: isTrashed, isVideo: isVideo, isScreenshot: isScreenshot, isSelfie: isSelfie, isLivePhoto: isLivePhoto,
                           dateCreated: dateCreated, dateText: dateText, searchKey: searchKey)
        a.isEdited = true; a.isCloudOnly = isCloudOnly; a.renderPath = path; a.renderSize = size; a.modified = modified
        return a
    }
}

struct AlbumCategory: Identifiable, Hashable {
    let id: String
    let title: String
    let icon: String
    let isSmart: Bool
    let assets: [PhotoAsset]
    let totalBytes: Int64
    /// The newest pictures in it, for its card on Shores; a group of only videos shows their first frames.
    let cover: [PhotoAsset]

    init(id: String, title: String, icon: String, isSmart: Bool, assets: [PhotoAsset]) {
        self.id = id; self.title = title; self.icon = icon; self.isSmart = isSmart; self.assets = assets
        self.totalBytes = assets.reduce(0) { $0 + max(0, $1.fileSize) }
        let photos = Array(assets.lazy.filter { !$0.isVideo }.prefix(3))
        self.cover = photos.isEmpty ? Array(assets.prefix(3)) : photos
    }
    static func == (a: AlbumCategory, b: AlbumCategory) -> Bool { a.id == b.id && a.assets.count == b.assets.count }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct AFCFileEntry: Identifiable, Hashable {
    var id: String { path }
    let name: String
    let path: String
    let isDirectory: Bool
    let size: Int64
    let modifiedDate: String
    /// When it was modified, down to the second where the device says so, as one number to sort by (20261110183448); 0 if unknown.
    var stamp: Int64 = 0
    var sizeText: String { isDirectory ? "—" : (size > 0 ? Fmt.bytes(size) : "—") }
    var kindText: String {
        if isDirectory { return "Folder" }
        let ext = (name as NSString).pathExtension.uppercased()
        return ext.isEmpty ? "File" : "\(Self.kinds.first { $0.value.contains(ext) }?.key ?? "File") · \(ext)"
    }
    private static let kinds: [String: Set<String>] = [
        "Photo": ["JPG", "JPEG", "HEIC", "HEIF", "PNG", "GIF", "WEBP", "DNG", "AVIF", "BMP", "TIF", "TIFF"],
        "Video": ["MOV", "MP4", "M4V", "3GP", "MKV", "WEBM", "AVI"],
        "Audio": ["MP3", "M4A", "AAC", "WAV", "OGG", "OPUS", "FLAC", "AMR", "M4R"]
    ]

    /// "10 Nov 2026 18:34:48" (iPhone) or "2026-11-10 18:34" (Android) as 20261110183448; 0 if it is neither.
    static func stamp(_ text: String) -> Int64 {
        let p = text.split { " -:".contains($0) }.map(String.init)
        guard p.count >= 3 else { return 0 }
        let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
        let yearFirst = p[0].count == 4
        guard let y = Int64(p[yearFirst ? 0 : 2]), let d = Int64(p[yearFirst ? 2 : 0]),
              let mo = Int64(p[1]) ?? months.firstIndex(of: p[1].lowercased()).map({ Int64($0 + 1) }), (1...12).contains(mo) else { return 0 }
        let time = (3..<6).map { $0 < p.count ? Int64(p[$0]) ?? 0 : 0 }
        return (y * 10_000 + mo * 100 + d) * 1_000_000 + time[0] * 10_000 + time[1] * 100 + time[2]
    }
}

/// Something a list can be sorted by, and what its two directions are called.
protocol SortOption: CaseIterable, Identifiable, Hashable, RawRepresentable where RawValue == String, AllCases: RandomAccessCollection {
    var ascendingLabel: String { get }
    var descendingLabel: String { get }
    /// Names start at A; sizes, dates and lengths start with the largest, newest and longest.
    var startsAscending: Bool { get }
}

enum FileSort: String, SortOption {
    case name = "Name", size = "Size", date = "Date Modified", kind = "Kind"
    var id: String { rawValue }
    var ascendingLabel: String { self == .size ? "Smallest First" : (self == .date ? "Oldest First" : "A to Z") }
    var descendingLabel: String { self == .size ? "Largest First" : (self == .date ? "Newest First" : "Z to A") }
    var startsAscending: Bool { self == .name || self == .kind }

    /// `listed` is a folder as the device's listing gives it: folders first, each part by name. Folders stay first, and equal
    /// items stay in name order. Folders have no size or kind of their own, so those leave them by name.
    static func sorted(_ listed: [AFCFileEntry], by field: FileSort, ascending: Bool) -> [AFCFileEntry] {
        let folders = listed.filter(\.isDirectory), files = listed.filter { !$0.isDirectory }
        func order<K: Comparable>(_ list: [AFCFileEntry], _ key: (AFCFileEntry) -> K, missing: K? = nil) -> [AFCFileEntry] {
            let keyed = list.enumerated().map { (at: $0.offset, key: key($0.element), item: $0.element) }
            return keyed.sorted { a, b in
                if a.key == b.key { return a.at < b.at }
                if a.key == missing { return false }
                if b.key == missing { return true }
                return ascending ? a.key < b.key : a.key > b.key
            }.map(\.item)
        }
        switch field {
        case .name: return ascending ? folders + files : folders.reversed() + files.reversed()
        case .size: return folders + order(files, { $0.size })
        case .date: return order(folders, { $0.stamp }, missing: 0) + order(files, { $0.stamp }, missing: 0)
        case .kind: return folders + order(files, { $0.kindText })
        }
    }
}

struct AppInfo: Identifiable, Hashable {
    let id: String
    let name: String
}

struct InfoRow: Identifiable, Hashable {
    var id: String { label }
    let label: String
    let value: String
    let symbol: String
}

struct DeviceDetails {
    var modelName = "iPhone"
    var productType = "—"
    var iosVersion = "—"
    var buildVersion = "—"
    var serialNumber = "—"
    var totalDiskBytes: Int64 = 0
    var freeDiskBytes: Int64 = 0
    var batteryPercent: Int? = nil
    var isCharging: Bool? = nil
    var cycleCount: Int? = nil
    var batteryHealth: Int? = nil
    var info: [InfoRow] = []
    var usedFraction: Double {
        totalDiskBytes > 0 ? Double(max(0, totalDiskBytes - freeDiskBytes)) / Double(totalDiskBytes) : 0
    }
}

enum MediaFilter: String, CaseIterable, Identifiable {
    case all = "All", photos = "Photos", videos = "Videos", live = "Live Photos"
    case screenshots = "Screenshots", favorites = "Favorites", heic = "HEIC"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .all: return "square.grid.2x2"
        case .photos: return "photo"
        case .videos: return "video"
        case .live: return "livephoto"
        case .screenshots: return "camera.viewfinder"
        case .favorites: return "heart"
        case .heic: return "doc"
        }
    }
    func matches(_ a: PhotoAsset) -> Bool {
        switch self {
        case .all: return true
        case .photos: return !a.isVideo
        case .videos: return a.isVideo
        case .live: return a.isLivePhoto
        case .screenshots: return a.isScreenshot
        case .favorites: return a.isFavorite
        case .heic: return a.isHEIC
        }
    }
}

enum SortField: String, SortOption {
    case date = "Date", size = "File Size", length = "Video Length", name = "Filename", originalName = "Original Name"
    case folder = "iPhone Folder", resolution = "Resolution", kind = "Kind"
    var id: String { rawValue }
    var ascendingLabel: String {
        switch self {
        case .date: return "Oldest First"
        case .size, .resolution: return "Smallest First"
        case .length: return "Shortest First"
        default: return "A to Z"
        }
    }
    var descendingLabel: String {
        switch self {
        case .date: return "Newest First"
        case .size, .resolution: return "Largest First"
        case .length: return "Longest First"
        default: return "Z to A"
        }
    }
    var startsAscending: Bool { ![.date, .size, .resolution, .length].contains(self) }
    /// Strict "a before b" for an ascending sort; ties fall back to the catalog order (Z_PK).
    func ascending(_ a: PhotoAsset, _ b: PhotoAsset) -> Bool? {
        switch self {
        case .date: return a.sortDate == b.sortDate ? nil : a.sortDate < b.sortDate
        case .size: return a.fileSize == b.fileSize ? nil : a.fileSize < b.fileSize
        case .length: return a.length == b.length ? nil : a.length < b.length
        case .name: return a.filename == b.filename ? nil : a.filename.localizedStandardCompare(b.filename) == .orderedAscending
        case .originalName: return a.originalFilename == b.originalFilename ? nil : a.originalFilename.localizedStandardCompare(b.originalFilename) == .orderedAscending
        case .folder: return a.directory == b.directory ? nil : a.directory < b.directory
        case .resolution: return a.sortPixels == b.sortPixels ? nil : a.sortPixels < b.sortPixels
        case .kind: return a.sortType == b.sortType ? nil : a.sortType < b.sortType
        }
    }

    static func sorted(_ list: [PhotoAsset], by field: SortField, ascending: Bool) -> [PhotoAsset] {
        list.sorted { a, b in
            // Photos have no length, so they follow the videos in both directions.
            if field == .length, (a.length > 0) != (b.length > 0) { return a.length > 0 }
            if let r = field.ascending(a, b) { return ascending ? r : !r }
            return a.id < b.id
        }
    }
}

enum SubfolderMode: String, CaseIterable, Identifiable {
    case flat = "One folder"
    case yearMonth = "By month (2026-11)"
    case iphoneFolder = "By iPhone folder (100APPLE)"
    case custom = "Custom pattern…"
    var id: String { rawValue }

    static var patternTokens: String { Pattern.tokens }

    /// The folder a pattern gives for one item, made safe for any drive ("/" or "\\" separates levels).
    static func folder(_ pattern: String, _ asset: PhotoAsset, album: String, device: String = "") -> String {
        let out = Pattern.render(pattern, asset, album: album, device: device, name: (asset.filename as NSString).deletingPathExtension)
        return out.split(whereSeparator: { $0 == "/" || $0 == "\\" }).map { Pattern.safe(String($0)) }
            .filter { !$0.isEmpty && $0 != "." && $0 != ".." }.joined(separator: "/")
    }
}

/// Folder and file-name patterns, shared with the Windows edition (Tests/golden/patterns.json checks both).
enum Pattern {
    static let tokens = "{year} {month} {monthName} {day} {hour} {minute} {second} {album} {folder} {device} {kind} {name}"
    private static let formatters: [String: DateFormatter] = Dictionary(uniqueKeysWithValues: ["yyyy", "MM", "MMMM", "dd", "HH", "mm", "ss"].map { f in
        let df = DateFormatter(); df.locale = Locale(identifier: "en_US_POSIX"); df.dateFormat = f
        return (f, df)
    })

    /// Replaces every token; a value never adds a folder level of its own ("/" inside a value becomes "-").
    static func render(_ pattern: String, _ asset: PhotoAsset, album: String, device: String, name: String) -> String {
        func date(_ f: String) -> String { asset.dateCreated.map { formatters[f]!.string(from: $0) } ?? "Unknown" }
        let folder = asset.directory.split(separator: "/").last.map(String.init) ?? "DCIM"
        let kind = asset.isVideo ? "Videos" : (asset.isScreenshot ? "Screenshots" : "Photos")
        var out = pattern
        for (k, v) in [("{year}", date("yyyy")), ("{month}", date("MM")), ("{monthName}", date("MMMM")), ("{day}", date("dd")),
                       ("{hour}", date("HH")), ("{minute}", date("mm")), ("{second}", date("ss")),
                       ("{album}", album.isEmpty ? "Photos" : album), ("{folder}", folder), ("{device}", device.isEmpty ? "iPhone" : device),
                       ("{kind}", kind), ("{name}", name)] where out.contains(k) {
            out = out.replacingOccurrences(of: k, with: v.replacingOccurrences(of: "/", with: "-"))
        }
        return out
    }

    /// One folder or file name, safe on Mac, Windows and exFAT drives alike.
    static func safe(_ s: String) -> String {
        var out = String(s.unicodeScalars.map { c -> Character in
            ("\\/:*?\"<>|".unicodeScalars.contains(c) || c.value < 0x20) ? "-" : Character(c)
        }).trimmingCharacters(in: .whitespaces)
        while out.hasSuffix(".") || out.hasSuffix(" ") { out.removeLast() }
        return out
    }

    /// The new name (without extension) a file-name pattern gives one item; nil keeps the device's name.
    static func fileStem(_ pattern: String, _ asset: PhotoAsset, album: String, device: String, original: String) -> String? {
        let p = pattern.trimmingCharacters(in: .whitespaces)
        guard !p.isEmpty else { return nil }
        let s = safe(render(p, asset, album: album, device: device, name: (original as NSString).deletingPathExtension)
            .replacingOccurrences(of: "/", with: "-"))
        return s.isEmpty || s == "." || s == ".." ? nil : s
    }
}

struct ExportOptions {
    var convertHEIC = false
    var skipExisting = true
    var useOriginalNames = false
    var setDates = true
    var includeLiveVideo = false
    var subfolder: SubfolderMode = .flat
    /// Copy the version edited in the Photos app, where there is one, instead of the original.
    var editedVersions = false
    /// For SubfolderMode.custom, e.g. "{year}/{month} {monthName}" or "{album}/{year}-{month}".
    var folderPattern = "{year}/{month}"
    /// The group being copied, for {album} in a pattern.
    var albumName = ""
    /// Renames each copy, e.g. "{year}-{month}-{day} {hour}.{minute}.{second}"; empty keeps the device's names.
    var namePattern = ""
    /// Wipes the GPS position from photos and videos as they land (no re-encoding).
    var removeLocation = false
    /// Writes "PortHop Reports/<date> <group>.csv" listing what was copied and what was not.
    var saveReport = true
    /// After copying, offer to remove the confirmed items from the phone (iPhone: through the camera interface).
    var removeAfterCopy = false
    /// For {device} in a pattern.
    var deviceName = ""
}

/// One line of a copy report.
struct ReportLine {
    enum Status: String { case copied = "Copied", skipped = "Already in the folder", failed = "Failed", cloud = "Only in iCloud", notCopied = "Not copied" }
    let status: Status
    let asset: PhotoAsset
    let savedAs: String
    let note: String
    /// The Live Photo video next to it, when it is known to be complete.
    var liveSavedAs = ""
}

struct ExportManifestEntry: Codable {
    let preferredPath: String
    let exportedPath: String
    let sourceRemotePath: String
    let sourceSize: Int64
    let exportedSize: Int64
}

struct ExportFailure: Identifiable {
    var id: Int64 { asset.id }
    let asset: PhotoAsset
    let reason: String
}

struct ExportProgress {
    var total = 0
    var copied = 0
    var skipped = 0
    var failed = 0
    var bytesDone: Int64 = 0
    var bytesTotal: Int64 = 0
    var bytesPerSecond: Double = 0
    var inFlight = 0
    var processed: Int { copied + skipped + failed }
    var shownCount: Int { min(total, processed + inFlight) }
    var fraction: Double {
        if bytesTotal > 0 { return min(1, Double(bytesDone) / Double(bytesTotal)) }
        return total > 0 ? Double(processed) / Double(total) : 0
    }
}

struct ExportSummary: Identifiable {
    let id = UUID()
    var destination: URL
    var total = 0
    var copied = 0
    var skipped = 0
    var liveVideos = 0
    /// Live Photo videos that are on the phone but didn't come across; the next run fetches them.
    var liveMissed = 0
    var failures: [ExportFailure] = []
    var notAttempted = 0
    var cancelled = false
    var disconnected = false
    var stalled = false
    /// The folder went away part-way (its drive was unplugged), or its drive filled up.
    var folderLost = false
    var folderFull = false
    var fatalError: String? = nil
    var bytesCopied: Int64 = 0
    var elapsed: TimeInterval = 0
    var report: [ReportLine] = []
    var reportURL: URL? = nil
    /// Set when the items went on to an Android phone ("Pixel 8 › DCIM/PortHop/Trips"), with what happened there.
    var sentTo: String? = nil
    var sentCount = 0
    var sentAlready = 0
    var sendFailures: [String] = []
    /// The options the copy ran with (for removing copied items afterwards).
    var options: ExportOptions? = nil
    /// Everything the copy was asked for, and the Android phone it was meant for, to carry on or try again.
    var assets: [PhotoAsset] = []
    var androidTarget: Device? = nil
    /// The device it came from: nothing is carried on with, or removed from, another one.
    var deviceID = ""
    /// It ended before every item had its turn.
    var stoppedShort: Bool { stalled || disconnected || cancelled || folderLost || folderFull }
    var isClean: Bool { failures.isEmpty && !stoppedShort && fatalError == nil }
}

/// Photos taken in one month, shown under that month's name while the group is sorted by date.
struct MonthSection: Sendable {
    let title: String
    let range: Range<Int>

    static func group(_ assets: [PhotoAsset]) -> [MonthSection] {
        let cal = Calendar.current
        let f = DateFormatter(); f.dateFormat = "MMMM yyyy"
        var out: [MonthSection] = [], start = 0, key = Int.min, end = Date.distantPast, from = Date.distantFuture
        for (i, a) in assets.enumerated() {
            // Most photos fall in the same month as the one before: only a new month needs the calendar.
            if let d = a.dateCreated, d >= from, d < end { continue }
            let next = a.dateCreated.map { d -> Int in let c = cal.dateComponents([.year, .month], from: d); return (c.year ?? 0) * 12 + (c.month ?? 1) } ?? -1
            if let d = a.dateCreated, let month = cal.dateInterval(of: .month, for: d) { from = month.start; end = month.end } else { from = .distantFuture; end = .distantPast }
            if next == key { continue }
            if i > start { out.append(MonthSection(title: title(assets[start], f), range: start..<i)) }
            start = i; key = next
        }
        if start < assets.count { out.append(MonthSection(title: title(assets[start], f), range: start..<assets.count)) }
        return out
    }
    private static func title(_ a: PhotoAsset, _ f: DateFormatter) -> String { a.dateCreated.map { f.string(from: $0) } ?? "No date" }
}
