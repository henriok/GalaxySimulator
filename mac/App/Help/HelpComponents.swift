import AppKit
import SwiftUI

/// Building blocks of the Help window: headings, paragraphs, key rows and the bundled screenshots
/// (mac/App/Help/Images, rendered by scripts/help_images.sh).
struct HelpHeading: View {
    let text: String
    var body: some View { Text(text).font(.title.bold()).padding(.bottom, 2) }
}

struct HelpSubheading: View {
    let text: String
    var body: some View { Text(text).font(.title3.bold()).padding(.top, 10) }
}

struct HelpParagraph: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(.init(text)).font(.body).lineSpacing(3).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
    }
}

/// A screenshot from the app with a caption; a grey placeholder when the image is missing.
struct HelpImage: View {
    let id: String
    let caption: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Group {
                if let url = Bundle.main.url(forResource: "help-\(id)", withExtension: "jpg"), let image = NSImage(contentsOf: url) {
                    Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                } else {
                    Rectangle().fill(.quaternary).aspectRatio(1.95, contentMode: .fit)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.08)))
            .accessibilityLabel(caption)
            Text(caption).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 6)
    }
}

/// "Dra · rotera" style rows: a control or shortcut and what it does.
struct HelpKeyTable: View {
    let rows: [(String, String)]
    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
            ForEach(rows, id: \.0) { key, text in
                GridRow {
                    Text(key).font(.callout.monospaced()).foregroundStyle(.orange)
                    Text(text).font(.callout).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(12)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// A named concept with a coloured dot (nebula kinds, planet ring colours, FAB letters).
struct HelpTerm: View {
    let title: String
    let text: String
    var color: Color = .accentColor
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle().fill(color).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.bold())
                Text(.init(text)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Grey box for "what is real and what is modelled".
struct HelpNote: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Label { Text(.init(text)).font(.callout).fixedSize(horizontal: false, vertical: true) } icon: {
            Image(systemName: "info.circle").foregroundStyle(.cyan)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.cyan.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }
}
