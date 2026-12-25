import SwiftUI
import AppKit

// The pieces every screen is built from, so titles, margins and empty pages match everywhere.

enum Page {
    static let margin: CGFloat = 24
    static let top: CGFloat = 14
}

/// The top of a screen: icon, title, one line of explanation, and that screen's own buttons.
struct PageHeader<Actions: View>: View {
    let symbol: String
    let color: Color
    let title: String
    var subtitle: String = ""
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            IconTile(symbol: symbol, color: color, size: 46)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 24, weight: .bold)).foregroundStyle(Theme.text).lineLimit(1)
                if !subtitle.isEmpty {
                    Text(subtitle).font(.system(size: 13)).foregroundStyle(Theme.secondary).monospacedDigit()
                        .lineLimit(2).truncationMode(.middle).fixedSize(horizontal: false, vertical: true).contentTransition(.numericText())
                }
            }
            .layoutPriority(1)
            Spacer(minLength: 12)
            HStack(spacing: 8) { actions }
        }
    }
}

extension PageHeader where Actions == EmptyView {
    init(symbol: String, color: Color, title: String, subtitle: String = "") {
        self.init(symbol: symbol, color: color, title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// A search field that matches the rest of the controls.
struct SearchField: View {
    let prompt: String
    @Binding var text: String
    var width: CGFloat = 220
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.secondary)
            TextField(prompt, text: $text).textFieldStyle(.plain)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.secondary) }.buttonStyle(.plain).help("Clear the search")
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 11).padding(.vertical, 7)
        .frame(width: width)
        .background(Capsule().fill(Color.primary.opacity(0.07)))
    }
}

/// A page with nothing on it yet: says what belongs here and offers the next step.
struct EmptyPage<Actions: View>: View {
    let symbol: String
    let title: String
    let text: String
    var color: Color = Theme.accent
    @ViewBuilder var actions: Actions
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 34, weight: .medium)).symbolRenderingMode(.hierarchical).foregroundStyle(color)
                .frame(width: 84, height: 84).background(Circle().fill(color.opacity(0.12)))
            Text(title).font(.system(size: 19, weight: .bold)).foregroundStyle(Theme.text)
            Text(text).font(.system(size: 13)).foregroundStyle(Theme.secondary).multilineTextAlignment(.center).frame(maxWidth: 420).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) { actions }.padding(.top, 4)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// One idea, explained in a line: used side by side to introduce a feature.
struct IdeaCard: View {
    let symbol: String
    let color: Color
    let title: String
    let text: String
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            IconTile(symbol: symbol, color: color, size: 38)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.text)
                Text(text).font(.system(size: 12.5)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentSurface(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// A phone drawn from plain shapes, holding whatever is on its screen.
struct PhoneFrame<Content: View>: View {
    var corner: CGFloat = 30
    @ViewBuilder var content: Content
    var body: some View {
        content
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .padding(corner * 0.18)
            .background(RoundedRectangle(cornerRadius: corner * 1.18, style: .continuous).fill(Color(white: 0.06)))
            .overlay(RoundedRectangle(cornerRadius: corner * 1.18, style: .continuous).strokeBorder(Color(white: 0.42), lineWidth: max(1, corner * 0.05)))
    }
}
