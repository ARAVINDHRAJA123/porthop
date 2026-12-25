import SwiftUI
import AppKit

// Safe to Wipe: what would be lost if a phone were erased today, and a list that empties as it is moved to the new one.

struct WipeCheckView: View {
    @ObservedObject var m: DeviceManager
    @State private var confirmStartOver = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let cat = DeviceManager.wipeCatalogue {
                    if let check = m.wipe { list(check, cat) } else { intro }
                } else {
                    EmptyPage(symbol: "checklist", title: "The app list is missing", text: "PortHop's own list of apps couldn't be read. Install PortHop again.") { EmptyView() }
                }
            }
            .padding(.horizontal, Page.margin).padding(.top, Page.top).padding(.bottom, 20)
            .frame(maxWidth: 980, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Safe to Wipe")
        .onAppear { m.openWipeCheck() }
        .onReceive(m.$backups) { m.noteBackupsForWipe($0) }
        .confirmationDialog("Start over?", isPresented: $confirmStartOver) {
            Button("Delete This List", role: .destructive) { m.startWipeOver() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This deletes the list and your ticks from this Mac. Nothing on either phone changes.") }
    }

    // MARK: Before the first read

    @ViewBuilder private var intro: some View {
        PageHeader(symbol: "checklist", color: Theme.accent, title: "Safe to Wipe",
                   subtitle: "Selling, trading in or resetting a phone? See what would be lost before you erase it.")
        HStack(alignment: .top, spacing: 12) {
            IdeaCard(symbol: "iphone", color: Theme.accent, title: "1. Connect the old phone", text: "PortHop reads which apps are on it and finds the ones that keep something only there: sign-in codes, chats, wallets, UPI.")
            IdeaCard(symbol: "checklist", color: Theme.warning, title: "2. Work through the list", text: "Each app comes with the steps to move it. Tick it off when it is done.")
            IdeaCard(symbol: "arrow.left.arrow.right", color: Theme.success, title: "3. Connect the new phone", text: "iPhone or Android. PortHop shows what isn't on it yet.")
        }
        .fixedSize(horizontal: false, vertical: true)
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Text("Which phone are you giving up?").font(.headline)
                if m.devices.isEmpty { waiting("Connect it with a cable, unlock it, and tap Trust or Allow if it asks.") }
                ForEach(m.devices, id: \.udid) { d in deviceRow(d, action: "Check This Phone") { m.readForWipe(d, asNew: false) } }
                message
            }
        }
        Text("PortHop reads the names of your apps and counts your photos. It can't see inside other apps, it never erases a phone, and the list stays on this Mac.")
            .font(.caption).foregroundStyle(Theme.secondary)
    }

    private func deviceRow(_ d: Device, action: String, run: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            IconTile(symbol: d.isAndroid ? "smartphone" : "iphone", color: Theme.accent, size: 34)
            Text(m.deviceNames[d.udid] ?? (d.isAndroid ? "Android phone" : "iPhone")).font(.system(size: 14, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 12)
            if m.wipeReading == d.udid {
                ProgressView().controlSize(.small)
                Text("Reading…").foregroundStyle(Theme.secondary)
            } else {
                Button(action, action: run).buttonStyle(PrimaryButtonStyle()).disabled(m.wipeReading != nil)
            }
        }
    }

    private func waiting(_ text: String) -> some View {
        var line = text
        if case .loading(let t) = m.phase { line = t }
        if case .needsTrust(let t) = m.phase { line = t }
        return Label(line, systemImage: "cable.connector").foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var message: some View {
        SetbackCard(m: m, area: .wipe)
        if !m.wipeMessage.isEmpty { Text(m.wipeMessage).font(.callout).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true) }
    }

    // MARK: The list

    @ViewBuilder private func list(_ c: WipeCheck.Check, _ cat: WipeCheck.Catalogue) -> some View {
        let sections = WipeCheck.sections(c, cat), v = WipeCheck.verdict(c, sections)
        PageHeader(symbol: "checklist", color: Theme.accent, title: "Safe to Wipe", subtitle: "What to move off \(c.old.name) before you erase it") {
            Button { savePDF(c) } label: { Label("Save as PDF…", systemImage: "doc.richtext") }.buttonStyle(SoftButtonStyle())
            Button { confirmStartOver = true } label: { Label("Start Over…", systemImage: "arrow.counterclockwise") }.buttonStyle(SoftButtonStyle())
        }
        HStack(alignment: .top, spacing: 12) {
            oldCard(c)
            Image(systemName: "arrow.right").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.secondary).frame(maxHeight: .infinity)
            newCard(c)
        }
        .fixedSize(horizontal: false, vertical: true)
        message
        VerdictCard(v: v)
        ForEach(sections) { s in SectionCard(m: m, section: s, oldConnected: m.wipeOldDevice != nil) }
        if let other = WipeCheck.otherMissing(c, cat), !other.isEmpty { OtherAppsCard(names: other) }
        lastSteps(c, ready: v.ready)
        Text("PortHop can't see inside other apps: a tick means you moved it, not that PortHop checked. The list stays on this Mac.")
            .font(.caption).foregroundStyle(Theme.secondary)
    }

    private func phoneCard<Content: View>(_ label: String, _ p: WipeCheck.Phone?, connected: Bool, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text(label).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.secondary)
                if connected { Circle().fill(Theme.success).frame(width: 6, height: 6); Text("Connected").font(.system(size: 12)).foregroundStyle(Theme.secondary) }
            }
            if let p {
                HStack(spacing: 12) {
                    IconTile(symbol: p.kind == "android" ? "smartphone" : (p.noun == "iPad" ? "ipad" : "iphone"), color: Theme.accent, size: 38)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(p.name).font(.system(size: 15, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                        Text("\(p.model == p.name ? "" : p.model + " · ")\(p.os) · \(Fmt.count(p.apps.count)) apps").font(.system(size: 12.5)).foregroundStyle(Theme.secondary).lineLimit(1)
                    }
                }
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentSurface(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func readAgain(_ p: WipeCheck.Phone, _ d: Device?, asNew: Bool) -> some View {
        HStack(spacing: 10) {
            Text("Read \(p.read.formatted(date: .abbreviated, time: .shortened))").font(.system(size: 12.5)).foregroundStyle(Theme.secondary)
            Spacer(minLength: 8)
            if let d {
                if m.wipeReading == d.udid { ProgressView().controlSize(.small) }
                else { Button("Read Again") { m.readForWipe(d, asNew: asNew) }.buttonStyle(.link).disabled(m.wipeReading != nil) }
            }
        }
    }

    private func oldCard(_ c: WipeCheck.Check) -> some View {
        phoneCard("Old phone", c.old, connected: m.wipeOldDevice != nil) { readAgain(c.old, m.wipeOldDevice, asNew: false) }
    }

    private func newCard(_ c: WipeCheck.Check) -> some View {
        phoneCard("New phone", c.new, connected: m.wipeNewDevice != nil) {
            if let new = c.new { readAgain(new, m.wipeNewDevice, asNew: true) }
            else {
                Picker("It will be an", selection: Binding(get: { c.target }, set: { m.setWipeTarget($0) })) {
                    Text("iPhone").tag("ios"); Text("Android").tag("android")
                }
                .pickerStyle(.segmented).fixedSize()
                if m.wipeCandidates.isEmpty { waiting("The steps below are for moving to an \(c.target == "ios" ? "iPhone" : "Android phone"). Connect it when you have it, to see what's missing there.").font(.system(size: 12.5)) }
            }
            ForEach(m.wipeCandidates, id: \.udid) { d in deviceRow(d, action: c.new == nil ? "Read This Phone" : "Use This One") { m.readForWipe(d, asNew: true) } }
        }
    }

    private func lastSteps(_ c: WipeCheck.Check, ready: Bool) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("When the list is done").font(.headline)
                    Text("You do these on \(c.old.name) yourself. PortHop never erases a phone.").font(.system(size: 12.5)).foregroundStyle(Theme.secondary)
                }
                ForEach(Array(WipeCheck.lastSteps(c).enumerated()), id: \.offset) { i, s in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("\(i + 1)").font(.system(size: 12, weight: .bold)).monospacedDigit().foregroundStyle(ready ? Theme.accent : Theme.secondary)
                            .frame(width: 22, height: 22).background(Circle().fill((ready ? Theme.accent : Color.primary).opacity(0.1)))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.title).font(.system(size: 13.5, weight: .semibold))
                            Text(s.detail).font(.system(size: 12.5)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
        }
    }

    private func savePDF(_ c: WipeCheck.Check) {
        let p = NSSavePanel()
        p.allowedContentTypes = [.pdf]
        p.nameFieldStringValue = "\(c.old.name) before wiping.pdf"
        guard p.runModal() == .OK, let url = p.url else { return }
        m.saveWipeList(to: url)
    }
}

private struct VerdictCard: View {
    let v: WipeCheck.Verdict
    private var color: Color { v.ready ? Theme.success : (v.lose > 0 ? Theme.danger : Theme.warning) }
    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().stroke(color.opacity(0.18), lineWidth: 5)
                Circle().trim(from: 0, to: v.total == 0 ? 1 : CGFloat(v.total - v.left) / CGFloat(v.total)).stroke(color, style: StrokeStyle(lineWidth: 5, lineCap: .round)).rotationEffect(.degrees(-90))
                if v.ready { Image(systemName: "checkmark").font(.system(size: 19, weight: .bold)).foregroundStyle(color) }
                else { Text("\(v.left)").font(.system(size: 19, weight: .bold)).monospacedDigit().foregroundStyle(Theme.text) }
            }
            .frame(width: 54, height: 54)
            VStack(alignment: .leading, spacing: 3) {
                Text(v.title).font(.system(size: 17, weight: .bold)).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
                Text(v.detail).font(.system(size: 13)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(color.opacity(0.09)))
        .contentSurface(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .animation(.easeOut(duration: 0.25), value: v)
        .accessibilityElement(children: .combine)
    }
}

private struct SectionCard: View {
    @ObservedObject var m: DeviceManager
    let section: WipeCheck.Section
    let oldConnected: Bool

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(section.title).font(.headline)
                        Text(section.why).font(.system(size: 12.5)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    if section.left == 0 { Label("Done", systemImage: "checkmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.success) }
                    else { Pill(symbol: "circle", text: "\(section.left) left") }
                }
                ForEach(section.blocks) { b in
                    Divider()
                    block(b)
                }
            }
        }
    }

    private func block(_ b: WipeCheck.Block) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(b.items) { i in row(i) }
            // Steps for apps that are all ticked off are out of the way.
            if b.items.contains(where: { $0.state != .done }) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(b.how).font(.system(size: 12.5)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    if b.link != nil || page(b) != nil {
                        HStack(spacing: 14) {
                            if let l = b.link, let url = URL(string: l) { Link(destination: url) { Label("Official help", systemImage: "arrow.up.right.square") }.help(l) }
                            if let p = page(b) { Button(p.title) { m.openForWipe(p.id) }.buttonStyle(.link) }
                        }
                        .font(.system(size: 12.5))
                    }
                }
                .padding(.leading, 30)
            }
        }
    }

    private func page(_ b: WipeCheck.Block) -> (id: String, title: String)? {
        guard oldConnected, let p = b.items.first?.page else { return nil }
        return (p, p == "nav_backup" ? "Open Backups" : (p == "nav_files" ? "Open Files" : "Copy photos"))
    }

    private func row(_ i: WipeCheck.Item) -> some View {
        Button { m.toggleWipe(i) } label: {
            HStack(spacing: 10) {
                Image(systemName: i.state == .verified ? "checkmark.seal.fill" : (i.state == .done ? "checkmark.circle.fill" : "circle"))
                    .font(.system(size: 17)).foregroundStyle(i.state == .todo ? Theme.secondary : Theme.success).frame(width: 20)
                Text(i.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(i.state == .done ? Theme.secondary : Theme.text).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                if !i.note.isEmpty {
                    Label(i.note, systemImage: i.onNew == true || i.state == .verified ? "checkmark" : (i.onNew == false ? "arrow.down.circle" : "info.circle"))
                        .font(.system(size: 12)).foregroundStyle(i.state == .verified ? Theme.success : (i.onNew == false ? Theme.warning : Theme.secondary))   // installed there says nothing about its data
                }
            }
            .frame(minHeight: 24).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(i.state == .verified)
        .help(i.state == .verified ? "Checked by PortHop" : (i.state == .done ? "Take the tick off" : "Tick when it is moved"))
        .accessibilityLabel("\(i.title)\(i.note.isEmpty ? "" : ", " + i.note)")
        .accessibilityValue(i.state == .todo ? "To do" : "Done")
    }
}

private struct OtherAppsCard: View {
    let names: [String]
    @State private var open = false
    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Button { open.toggle() } label: {
                    HStack {
                        Text("\(Fmt.count(names.count)) other app\(names.count == 1 ? " isn't" : "s aren't") on the new phone").font(.headline).foregroundStyle(Theme.text)
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.secondary).rotationEffect(.degrees(open ? 90 : 0))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityValue(open ? "Expanded" : "Collapsed")
                if open {
                    WrapLayout(spacing: 6) {
                        ForEach(names, id: \.self) { n in Text(n).font(.system(size: 12)).padding(.horizontal, 9).padding(.vertical, 4).background(Capsule().fill(Theme.raised)) }
                    }
                }
            }
        }
    }
}
