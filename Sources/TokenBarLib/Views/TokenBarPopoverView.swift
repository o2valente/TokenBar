import AppKit
import SwiftUI

/// A persistent SwiftUI hierarchy lets disclosures animate without NSMenu rebuilding them.
struct TokenBarPopoverView: View {
    @ObservedObject var manager: ProviderManager
    let refresh: () -> Void
    let openSettings: () -> Void
    let quit: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            if manager.sortedEnabledConfigs.isEmpty {
                Text("No providers enabled")
                    .foregroundStyle(.secondary)
                    .frame(width: 260)
                    .padding()
            } else {
                ScrollView {
                    MenuBarDropdownGridView(providers: manager.sortedEnabledConfigs.map { config in
                        let type = ProviderCatalog.type(for: config.typeId)
                        return (
                            id: config.id,
                            name: config.label,
                            icon: type?.iconSymbol ?? "questionmark.circle",
                            appIcon: ProviderCatalog.appIcon(for: config.typeId),
                            snapshot: manager.snapshots[config.id],
                            error: manager.errors[config.id],
                            isLoading: manager.loadingProviders.contains(config.id)
                        )
                    })
                }
                .scrollBounceBehavior(.basedOnSize)
                .fixedSize()
                .frame(maxHeight: 620)
            }

            Divider()

            HStack(spacing: 16) {
                Button(action: refresh) {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .keyboardShortcut("r")
                Spacer()
                Button(action: openSettings) {
                    Label("Settings…", systemImage: "gearshape")
                }
                .keyboardShortcut(",")
                Button("Quit", action: quit)
                    .keyboardShortcut("q")
            }
            .buttonStyle(.borderless)
            .font(.system(size: 12))
            .padding(12)
        }
        .fixedSize()
    }
}
