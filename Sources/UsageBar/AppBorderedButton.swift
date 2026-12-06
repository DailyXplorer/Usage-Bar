import AppKit
import SwiftUI

struct AppBorderedButton: View {
    static let fontSize: CGFloat = 11
    static let fontWeight = Font.Weight.medium

    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(Self.labelFont)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    static var labelFont: Font {
        AppTheme.font(size: fontSize, weight: fontWeight)
    }
}

struct AppBorderedMenu<Option: Hashable>: View {
    let title: String
    let options: [Option]
    @Binding var selection: Option
    let optionLabel: (Option) -> String

    @State private var anchorView: NSView?

    var body: some View {
        Button(action: presentMenu) {
            HStack(spacing: 5) {
                Text(optionLabel(selection))
                    .font(AppBorderedButton.labelFont)
                    .monospacedDigit()
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .background(AppMenuAnchorView(anchorView: $anchorView))
        .accessibilityLabel("\(title), \(optionLabel(selection))")
    }

    @MainActor
    private func presentMenu() {
        guard let anchor = anchorView else { return }
        let menu = NSMenu()
        let coordinator = AppMenuSelectionCoordinator { index in
            guard options.indices.contains(index) else { return }
            selection = options[index]
        }
        for (index, option) in options.enumerated() {
            let item = NSMenuItem(
                title: optionLabel(option),
                action: #selector(AppMenuSelectionCoordinator.selectItem(_:)),
                keyEquivalent: ""
            )
            item.target = coordinator
            item.tag = index
            item.state = option == selection ? .on : .off
            menu.addItem(item)
        }
        menu.minimumWidth = anchor.bounds.width
        let origin = NSPoint(x: 0, y: anchor.isFlipped ? anchor.bounds.height + 4 : -4)
        withExtendedLifetime(coordinator) {
            _ = menu.popUp(positioning: nil, at: origin, in: anchor)
        }
    }
}

@MainActor
private final class AppMenuSelectionCoordinator: NSObject {
    private let onSelect: (Int) -> Void

    init(onSelect: @escaping (Int) -> Void) {
        self.onSelect = onSelect
    }

    @objc func selectItem(_ sender: NSMenuItem) {
        onSelect(sender.tag)
    }
}

private struct AppMenuAnchorView: NSViewRepresentable {
    @Binding var anchorView: NSView?

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            anchorView = view
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if anchorView !== nsView {
            DispatchQueue.main.async {
                anchorView = nsView
            }
        }
    }
}
