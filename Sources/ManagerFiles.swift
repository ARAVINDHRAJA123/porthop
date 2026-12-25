import SwiftUI
import AppKit

// The file browser: an app's shared files or Android storage, and copying both ways.

extension DeviceManager {
    // MARK: File browser

    func openBrowser(app: String?) {
        guard let device, let tools else { return }
        clearSetback(.files, loading: afcApp == app)
        afcApp = app
        afcRoot = device.isAndroid ? Android.storageRoot : "/"
        afcPath = afcRoot
        showFiles([])
        afcSelection.removeAll()
        afcMessage = ""
        afcLoading = true
        browseToken += 1
        let token = browseToken
        Task.detached {
            var root = device.isAndroid ? Android.storageRoot : "/"
            var entries = DeviceManager.listDir(root, app: app, device: device, tools: tools)
            // An app's shared area is a "Documents" folder inside its container; start there.
            if app != nil, entries.contains(where: { $0.isDirectory && $0.name == "Documents" }) {
                root = "/Documents"
                entries = AFC.list(root, app: app, device: device, tools: tools)
            }
            let finalRoot = root, finalEntries = entries, silent = entries.isEmpty && !DeviceManager.answers(device, tools)
            await MainActor.run {
                guard token == self.browseToken else { return }
                self.afcRoot = finalRoot
                self.afcPath = finalRoot
                self.showFiles(finalEntries)
                self.afcLoading = false
                if silent { self.stuck(.files, "The folder could not be read.", cause: device.isAndroid ? .adb : .unplugged, loading: true) { self.openBrowser(app: app) } }
                self.runPendingUploads()
            }
        }
    }

    func browse(_ path: String, keepMessage: Bool = false) {
        guard let device, let tools else { return }
        afcLoading = true
        clearSetback(.files, loading: true)
        browseToken += 1
        let token = browseToken
        let app = afcApp
        Task.detached {
            let entries = DeviceManager.listDir(path, app: app, device: device, tools: tools)
            let silent = entries.isEmpty && !DeviceManager.answers(device, tools)
            await MainActor.run {
                guard token == self.browseToken else { return }
                self.afcPath = path
                self.showFiles(entries)
                self.afcSelection.removeAll()
                self.afcLoading = false
                if !keepMessage { self.afcMessage = "" }
                if silent { self.stuck(.files, "The folder could not be read.", cause: device.isAndroid ? .adb : .unplugged, loading: true) { self.browse(path) } }
                self.runPendingUploads()
            }
        }
    }

    /// Whether the device still answers: tells an empty folder from one that couldn't be read.
    nonisolated static func answers(_ device: Device, _ tools: Tools) -> Bool {
        device.isAndroid ? Android.shell("echo ok", device: device, tools: tools, timeout: 15)?.contains("ok") == true : AFC.isConnected(device, tools: tools)
    }

    /// Adds files to the folder they were meant for, even when another one is open now.
    func browseThenUpload(_ urls: [URL], to dir: String) {
        if afcPath == dir { upload(urls) } else { pendingUploads = urls; browse(dir) }
    }

    var canBrowseUp: Bool { afcPath != afcRoot && afcPath != "/" }

    func browseUp() {
        guard canBrowseUp else { return }
        let parent = (afcPath as NSString).deletingLastPathComponent
        browse(parent.isEmpty ? "/" : parent)
    }

    func stopTransfer() { transferJob?.cancel() }

    /// Device → Mac for the selected files and folders.
    func downloadAFCSelection(to folder: URL) {
        download(afcEntries.filter { afcSelection.contains($0.path) }, app: afcApp, to: folder)
    }

    /// Device → Mac for files and folders, never overwriting. Used by the file browser and by Android folder hops.
    func download(_ chosen: [AFCFileEntry], app: String?, to folder: URL) {
        guard let device, let tools, !chosen.isEmpty, !afcBusy else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let job = ExportJob()
        transferJob = job
        afcBusy = true
        clearSetback(.files)
        afcMessageIsError = false
        afcMessage = "Copying \(chosen.count) item\(chosen.count == 1 ? "" : "s") to your Mac…"
        androidCopied = []
        Task.detached {
            var saved: [URL] = []
            var pairs: [Cleanup.AndroidPair] = []
            var missing: [AFCFileEntry] = []
            var next = 0
            var reserved = Set<String>()
            for (i, entry) in chosen.enumerated() {
                if job.isCancelled { break }
                await MainActor.run { self.afcMessage = "Copying \(i + 1) of \(chosen.count) to your Mac: \(entry.name)" }
                let remote = entry.path.hasPrefix("/") ? String(entry.path.dropFirst()) : entry.path
                var dest = folder.appendingPathComponent(entry.name)
                if FileManager.default.fileExists(atPath: dest.path) || reserved.contains(dest.path) {
                    dest = Exporter.uniqueURL(for: dest, avoiding: reserved)
                }
                reserved.insert(dest.path)
                if device.isAndroid {
                    _ = Android.pull(entry.path, to: dest, device: device, tools: tools, onStart: { job.track($0) })
                } else {
                    let args = device.baseArgs + AFC.container(app) + ["--", "get"] + (entry.isDirectory ? ["-r"] : []) + [remote, dest.path]
                    _ = Shell.run(tools.afc, args, onStart: { job.track($0) })
                }
                job.clear()
                let ok = FileManager.default.fileExists(atPath: dest.path) && (entry.isDirectory || entry.size <= 0 || AFC.fileSize(dest) == entry.size)
                if ok && !job.isCancelled {
                    saved.append(dest)
                    if device.isAndroid && entry.isDirectory { pairs.append(Cleanup.AndroidPair(remote: entry.path, local: dest)) }
                } else {
                    if !entry.isDirectory { try? FileManager.default.removeItem(at: dest) }
                    missing.append(entry)
                }
                next = i + 1
            }
            let done = saved, copiedFolders = pairs, again = missing, rest = missing + chosen[next...]
            let room = VolumeInfo.freeSpace(at: folder)
            let cancelled = job.isCancelled
            await MainActor.run {
                self.afcBusy = false
                self.transferJob = nil
                self.androidCopied = copiedFolders
                let missed = chosen.count - done.count
                self.afcMessageIsError = missed > 0 && !cancelled
                self.afcMessage = cancelled ? "Stopped. \(done.count) of \(chosen.count) copied."
                    : (missed == 0 ? "Copied \(done.count) item\(done.count == 1 ? "" : "s") to “\(folder.lastPathComponent)”."
                                   : "Copied \(done.count) of \(chosen.count). \(missed) could not be copied.")
                if cancelled && !rest.isEmpty { self.carryOn[.files] = { self.download(rest, app: app, to: folder) } }
                if missed > 0 && !cancelled && !again.isEmpty {
                    let need = again.reduce(Int64(0)) { max($0, $1.size) }, full = room.map { $0 < need + 1_000_000 } ?? false
                    self.stuck(.files, self.afcMessage, cause: full ? .space : (FileManager.default.isWritableFile(atPath: folder.path) ? nil : .saving), label: "Copy Those Again") {
                        self.download(again, app: app, to: folder)
                    }
                    self.afcMessage = ""
                }
                if !done.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(done) }
            }
        }
    }

    /// Mac → device: adds files or folders to the folder being shown (apps' shared folders only).
    func upload(_ urls: [URL]) {
        guard let device, let tools, canAddFiles, !urls.isEmpty, !afcBusy else { return }
        let app = afcApp
        let dir = afcPath
        let names = Set(afcEntries.map(\.name))
        let job = ExportJob()
        transferJob = job
        afcBusy = true
        clearSetback(.files)
        afcMessageIsError = false
        let android = device.isAndroid
        let target = android ? "“\((afcPath as NSString).lastPathComponent)”" : (currentApp?.name ?? "the app")
        let kind = deviceKind
        afcMessage = "Adding \(urls.count) item\(urls.count == 1 ? "" : "s") to \(target)…"
        Task.detached {
            var existing = names
            var added = 0
            var missing: [URL] = []
            var next = 0
            for (i, url) in urls.enumerated() {
                if job.isCancelled { break }
                await MainActor.run { self.afcMessage = "Adding \(i + 1) of \(urls.count) to \(target): \(url.lastPathComponent)" }
                let ok = android ? Android.push(url, intoDir: dir, existing: &existing, device: device, tools: tools, onStart: { job.track($0) })
                                 : AFC.put(url, intoDir: dir, existing: &existing, app: app, device: device, tools: tools, onStart: { job.track($0) })
                if ok { added += 1 } else { missing.append(url) }
                job.clear()
                next = i + 1
            }
            let after = DeviceManager.listDir(dir, app: app, device: device, tools: tools)
            let total = added, again = missing, rest = missing + urls[next...]
            let cancelled = job.isCancelled
            await MainActor.run {
                self.afcBusy = false
                self.transferJob = nil
                if self.afcApp == app, self.afcPath == dir { self.showFiles(after) }
                let missed = urls.count - total
                self.afcMessageIsError = missed > 0 && !cancelled
                self.afcMessage = cancelled ? "Stopped. \(total) of \(urls.count) added."
                    : (missed == 0 ? "Added \(total) item\(total == 1 ? "" : "s") to \(target)." + (android ? "" : " Open the app on the \(kind) to see \(total == 1 ? "it" : "them").")
                                   : "Added \(total) of \(urls.count). \(missed) could not be added.")
                if cancelled && !rest.isEmpty { self.carryOn[.files] = { if self.afcApp == app { self.browseThenUpload(rest, to: dir) } } }
                if missed > 0 && !cancelled {
                    self.stuck(.files, self.afcMessage, label: "Add Those Again") { if self.afcApp == app { self.browseThenUpload(again, to: dir) } }
                    self.afcMessage = ""
                }
                if missed == 0 && !cancelled { NSSound(named: "Glass")?.play() }
            }
        }
    }

    func newFolder(named name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/", with: "-")
        guard let device, let tools, canAddFiles, !clean.isEmpty, !afcBusy else { return }
        let app = afcApp
        let path = afcPath == "/" ? "/\(clean)" : "\(afcPath)/\(clean)"
        let dir = afcPath
        afcLoading = true
        Task.detached {
            let ok = device.isAndroid ? Android.mkdir(path, device: device, tools: tools) : AFC.mkdir(path, app: app, device: device, tools: tools)
            await MainActor.run {
                self.afcMessageIsError = false
                self.afcMessage = ok ? "Created “\(clean)”." : ""
                self.browse(dir, keepMessage: true)
                if !ok { self.stuck(.files, "“\(clean)” could not be created.", cause: device.isAndroid ? .adb : .locked) { self.newFolder(named: name) } }
            }
        }
    }
}
