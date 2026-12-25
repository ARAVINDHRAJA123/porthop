#if UITEST
import SwiftUI
import AppKit
import QuartzCore

// Test builds only: PORTHOP_PERF=<file> scrolls, resizes and changes pages by itself and writes how many frames were late.

@MainActor
final class PerfProbe: NSObject {
    static let shared = PerfProbe()
    private var out = "", started = false
    private var stamps: [Double] = [], step: ((Double) -> Void)?, begun = 0.0

    func run(_ m: DeviceManager) {
        guard testEnv("PERF") != nil, !started, #available(macOS 14.0, *),
              let w = NSApp.windows.first(where: { $0.canBecomeMain && $0.isVisible }) else { return }
        started = true
        Task { @MainActor in
            let screen = w.screen ?? NSScreen.main!
            note("screen \(Int(screen.frame.width))x\(Int(screen.frame.height)) up to \(screen.maximumFramesPerSecond) Hz; window \(Int(w.frame.width))x\(Int(w.frame.height)); \(m.allAlbums.first { $0.id == "smart_all" }?.assets.count ?? 0) items")
            w.setFrame(screen.visibleFrame.insetBy(dx: 40, dy: 20), display: true)
            w.orderFrontRegardless()
            await rest(3.5)
            if testEnv("PERF_ONLY") == "pages" {   // for a profiler to watch
                for _ in 0..<4 { for p in ["nav_device", "nav_home", "nav_files", "nav_home", "nav_backup", "nav_home", "smart_all", "nav_home"] { m.selection = p; await rest(0.5) } }
                note("done"); NSApp.terminate(nil); return
            }
            if testEnv("PERF_ONLY") == "scroll" {
                for _ in 0..<4 { await scroll("shores, scrolling", w, speed: 900, seconds: 2.5) }
                UserDefaults.standard.set(false, forKey: "gridMode"); m.selection = "smart_all"; await rest(2)
                for _ in 0..<3 { await scroll("library list, fast flick", w, speed: 14000, seconds: 2) }
                UserDefaults.standard.removeObject(forKey: "gridMode")
                note("done"); NSApp.terminate(nil); return
            }
            await measure("shores, nothing moving", w, 1.5) { _ in }
            await scroll("shores, scrolling", w, speed: 900, seconds: 3)
            for page in ["nav_device", "nav_home", "nav_files", "nav_home", "nav_backup", "nav_home", "smart_all", "nav_home"] {
                m.selection = page
                await measure("change page to \(page)", w, 0.8) { _ in }
                await rest(1.2)
            }
            let old = w.frame
            await measure("shores, resizing the window", w, 2.5) { t in
                var f = old; f.size.width = old.width - 160 * (0.5 - 0.5 * cos(t * 5)); w.setFrame(f, display: true)
            }
            w.setFrame(old, display: true)
            for grid in [true, false] {
                UserDefaults.standard.set(grid, forKey: "gridMode")
                m.selection = "smart_all"
                await rest(4)
                await scroll("library \(grid ? "grid" : "list"), scrolling", w, speed: 2500, seconds: 5)
                await rest(1)
                await scroll("library \(grid ? "grid" : "list"), fast flick", w, speed: 14000, seconds: 3)
                if grid, let a = m.visibleAssets.dropFirst(6).first {
                    await rest(1.5)
                    m.selectedIDs = [a.id]
                    await measure("library grid, selecting", w, 0.6) { _ in }
                }
                m.selection = "nav_home"
                await rest(1.5)
            }
            UserDefaults.standard.removeObject(forKey: "gridMode")
            note("done")
            NSApp.terminate(nil)
        }
    }

    private func note(_ s: String) { out += s + "\n"; try? out.write(toFile: testEnv("PERF") ?? "", atomically: true, encoding: .utf8) }
    private func rest(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(s * 1e9)) }

    @available(macOS 14.0, *)
    private func scroll(_ name: String, _ w: NSWindow, speed: Double, seconds: Double) async {
        func all(_ v: NSView) -> [NSScrollView] { (v as? NSScrollView).map { [$0] } ?? [] + v.subviews.flatMap(all) }
        guard let root = w.contentView, let s = all(root).max(by: { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) }), let doc = s.documentView else { note("\(name): nothing to scroll"); return }
        let clip = s.contentView, start = clip.bounds.origin.y
        await measure(name, w, seconds) { t in
            let room = max(1, doc.frame.height - clip.bounds.height), raw = (start + t * speed).truncatingRemainder(dividingBy: room * 2)
            clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: raw > room ? 2 * room - raw : raw))
            s.reflectScrolledClipView(clip)
        }
    }

    @available(macOS 14.0, *)
    private func measure(_ name: String, _ w: NSWindow, _ seconds: Double, _ each: @escaping (Double) -> Void) async {
        stamps = []; begun = CACurrentMediaTime(); step = each
        let link = w.contentView!.displayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        await rest(seconds)
        link.invalidate(); step = nil
        let gaps = zip(stamps.dropFirst(), stamps).map { ($0 - $1) * 1000 }.sorted()
        guard let worst = gaps.last else { note("\(name): no frames"); return }
        let late = gaps.reduce(0) { $0 + max(0, Int(($1 / 8.333).rounded()) - 1) }
        note(String(format: "%@: %.0f fps, %d late of %d, 95%% under %.1f ms, worst %.0f ms", name.padding(toLength: 34, withPad: " ", startingAt: 0),
                    Double(gaps.count) / (gaps.reduce(0, +) / 1000), late, gaps.count + late, gaps[gaps.count * 95 / 100], worst))
    }

    @objc private func tick(_ link: AnyObject) {
        let now = CACurrentMediaTime()
        stamps.append(now)
        step?(now - begun)
    }
}
#endif
