//
//  PunktoDroplet.swift
//  Punkto
//
//  A companion for Punkto, the menu bar app: it shows and hides the apps
//  Punkto hid, and opens the Punkto Bar or its panel, from the shelf or a shortcut.
//  Punkto does the hiding; this droplet only sends it the punkto:// requests
//  it already takes from any app.
//

import AppKit
import Combine
import DroppyKit
import SwiftUI

/// The class Droppy's loader instantiates, named in the bundle's
/// `NSPrincipalClass`. Keep it empty: it runs before the host is ready.
@objc(PunktoPrincipal)
public final class PunktoPrincipal: NSObject, DropletPrincipal {
    public override init() { super.init() }

    @MainActor public func makeDroplet() -> AnyObject { PunktoDroplet() }
}

/// Where Punkto stands on this Mac.
public enum PunktoAvailability: Equatable, Sendable {
    /// Not found by its bundle identifier.
    case notInstalled
    /// Installed and not running. A request launches it.
    case installed
    /// Running, so a request acts at once.
    case running
}

/// The requests Punkto answers. None of them changes anything Punkto saved.
public enum PunktoRequest: String, Sendable {
    /// Shows the hidden apps, or hides them again.
    case toggle
    /// Shows the hidden apps, and does nothing when they already show.
    case show
    /// Hides them again, and does nothing when they are already hidden.
    case hide
    /// Opens the bar below the menu bar that lists the hidden apps, or closes it.
    /// With the bar off in Punkto, shows or hides the apps instead.
    case bar
    /// Opens Punkto's panel, also when Punkto has no menu bar icon.
    case panel

    var url: URL { URL(string: "punkto://\(rawValue)")! }
}

@MainActor
public final class PunktoDroplet: NSObject, ObservableObject, Droplet {
    /// Must equal `DroppyDropletID` in the bundle's Info.plist and `id` in
    /// droplet.json. The loader refuses the bundle if the three disagree.
    public nonisolated static let id: DropletID = "punkto"

    /// Punkto's release bundle identifier.
    nonisolated static let bundleIdentifier = "org.thaw.punkto"
    /// Punkto's page on the Thaw website, with the download.
    static let downloadPage = URL(string: "https://thaw.run/punkto")!
    static let symbol = "smallcircle.filled.circle"

    @Published public private(set) var availability: PunktoAvailability = .notInstalled

    private var host: DropletHost?
    private var observers: [NSObjectProtocol] = []

    public func activate(host: DropletHost) throws {
        self.host = host
        refreshAvailability()

        // Follow Punkto starting and quitting, so the status stays current.
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard app?.bundleIdentifier == Self.bundleIdentifier else { return }
                MainActor.assumeIsolated { self?.refreshAvailability() }
            })
        }

        let shortcuts: [(PunktoRequest, String)] = [
            (.toggle, "Show or hide Punkto's hidden apps"),
            (.bar, "Open or close the Punkto Bar"),
            (.panel, "Open Punkto's panel"),
        ]
        for (request, title) in shortcuts {
            host.shortcuts.register(id: request.rawValue, title: title, defaultShortcut: nil) { [weak self] in
                self?.send(request)
            }
        }
    }

    public func deactivate() {
        // Everything activate() started stops here. The host unregisters the shortcut.
        let center = NSWorkspace.shared.notificationCenter
        observers.forEach(center.removeObserver)
        observers = []
        host = nil
    }

    /// Punkto's own icon, while Punkto is installed.
    var icon: NSImage? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleIdentifier)
            .map { NSWorkspace.shared.icon(forFile: $0.path) }
    }

    /// Reads whether Punkto is installed and running.
    public func refreshAvailability() {
        let next: PunktoAvailability
        if !NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleIdentifier).isEmpty {
            next = .running
        } else if NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleIdentifier) != nil {
            next = .installed
        } else {
            next = .notInstalled
        }
        if next != availability { availability = next }
    }

    /// Sends Punkto a request. Without Punkto, opens its page instead.
    public func send(_ request: PunktoRequest) {
        guard host != nil else { return }
        refreshAvailability()
        guard availability != .notInstalled else {
            getPunkto()
            return
        }
        // Droppy's workspace service opens only http, https, mailto and file, so punkto:// goes
        // through NSWorkspace, as the Thaw droplet does for thaw://. Punkto stays in the background.
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.open(request.url, configuration: configuration) { [weak self] _, error in
            Task { @MainActor [weak self] in
                guard let host = self?.host else { return }
                if let error {
                    host.log.error("Could not open \(request.url.absoluteString): \(error.localizedDescription)")
                    host.feedback.play(.failure)
                } else {
                    host.feedback.play(.tick)
                }
            }
        }
    }

    /// Opens Punkto's page, where it can be downloaded.
    public func getPunkto() {
        host?.workspace.open(Self.downloadPage)
    }
}

extension PunktoAvailability {
    var status: String {
        switch self {
        case .notInstalled: "Punkto is not installed"
        case .installed: "Punkto opens when you use it"
        case .running: "Punkto is running"
        }
    }

    var pill: String {
        switch self {
        case .notInstalled: "Not installed"
        case .installed: "Not running"
        case .running: "Running"
        }
    }
}

// MARK: - Shelf widget

extension PunktoDroplet: ShelfWidgetProviding {
    public var widgetDescriptors: [ShelfWidgetDescriptor] {
        [
            ShelfWidgetDescriptor(
                id: "punkto",
                title: "Punkto",
                systemImage: PunktoDroplet.symbol,
                layoutTraits: ShelfWidgetLayoutTraits(
                    preferredSoloWidth: 380,
                    preferredPairedWidth: 190,
                    contentHeight: .fixed(96)
                )
            )
        ]
    }

    public func makeWidgetView(_ id: ShelfWidgetID, context: ShelfWidgetContext) -> AnyView {
        AnyView(PunktoWidget(droplet: self, context: context))
    }

    public func makeWidgetSettingsPopover(_ id: ShelfWidgetID) -> AnyView? { nil }
}

/// A header, Punkto's status and its requests. Paired, the header carries one
/// button that toggles.
private struct PunktoWidget: View {
    @ObservedObject var droplet: PunktoDroplet
    let context: ShelfWidgetContext

    /// White on the notch; the system's label colours where the host asks for adaptive text.
    private var primaryText: Color {
        context.usesAdaptiveForegrounds ? AdaptiveColors.primaryTextAuto : AdaptiveColors.notchSurfacePrimaryText
    }

    private var secondaryText: Color {
        context.usesAdaptiveForegrounds ? AdaptiveColors.secondaryTextAuto : AdaptiveColors.notchSurfaceSecondaryText
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DroppySpacing.sm) {
            HStack(spacing: DroppySpacing.xsm) {
                if let icon = droplet.icon {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 16, height: 16)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: PunktoDroplet.symbol)
                        .font(.system(size: 12, weight: .medium))
                }
                Text("Punkto")
                    .font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 0)
                if context.isCompact, droplet.availability != .notInstalled {
                    Button {
                        droplet.send(.toggle)
                    } label: {
                        Image(systemName: "eye")
                    }
                    .buttonStyle(DroppyWashCircleButtonStyle(
                        diameter: context.headerWashControlSize,
                        usesAdaptiveForegrounds: context.usesAdaptiveForegrounds
                    ))
                    .help("Show or hide the hidden apps")
                    .accessibilityLabel("Show or hide the hidden apps")
                }
            }
            .foregroundStyle(secondaryText)

            Text(droplet.availability.status)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(primaryText)
                .lineLimit(2)

            Spacer(minLength: 0)

            if droplet.availability == .notInstalled {
                Button("Get Punkto") { droplet.getPunkto() }
                    .buttonStyle(DroppyWashPillButtonStyle(
                        height: context.washControlSize,
                        tone: .accent(.accentColor),
                        usesAdaptiveForegrounds: context.usesAdaptiveForegrounds
                    ))
            } else if !context.isCompact {
                HStack(spacing: DroppySpacing.sm) {
                    Button("Show hidden apps") { droplet.send(.show) }
                        .buttonStyle(DroppyWashPillButtonStyle(
                            height: context.washControlSize,
                            tone: .accent(.accentColor),
                            usesAdaptiveForegrounds: context.usesAdaptiveForegrounds
                        ))
                    Button("Hide them") { droplet.send(.hide) }
                        .buttonStyle(DroppyWashPillButtonStyle(
                            height: context.washControlSize,
                            usesAdaptiveForegrounds: context.usesAdaptiveForegrounds
                        ))
                    Spacer(minLength: 0)
                    Button {
                        droplet.send(.panel)
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                    }
                    .buttonStyle(DroppyWashCircleButtonStyle(
                        diameter: context.washControlSize,
                        usesAdaptiveForegrounds: context.usesAdaptiveForegrounds
                    ))
                    .help("Open Punkto's panel")
                    .accessibilityLabel("Open Punkto's panel")
                }
            }
        }
        .padding(context.contentInsets)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { droplet.refreshAvailability() }
    }
}

// MARK: - Settings pane

extension PunktoDroplet: SettingsPaneProviding {
    public func makeSettingsPane(context: SettingsPaneContext) -> AnyView {
        AnyView(PunktoSettings(droplet: self))
    }

    public var settingsSearchEntries: [SettingsSearchEntry] {
        [SettingsSearchEntry(title: "Punkto", keywords: ["menu bar", "hidden apps", "hide", "show", "bar", "panel"])]
    }
}

private struct PunktoSettings: View {
    @ObservedObject var droplet: PunktoDroplet

    var body: some View {
        VStack(alignment: .leading, spacing: DroppySpacing.lg) {
            DropletSettingsCard {
                DropletControlRow(
                    title: "Punkto",
                    icon: PunktoDroplet.symbol,
                    infoTip: "Punkto is a separate app that hides the menu bar apps you choose. This droplet asks it to show or hide them."
                ) {
                    DropletValuePill(text: droplet.availability.pill)
                }
                if droplet.availability == .notInstalled {
                    DropletSettingsDivider()
                    DropletControlRow(title: "Punkto needs macOS 27") {
                        Button("Get Punkto") { droplet.getPunkto() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    }
                }
            }

            DropletSettingsCard {
                DropletControlRow(title: "Hidden apps") {
                    HStack(spacing: DroppySpacing.sm) {
                        Button("Show") { droplet.send(.show) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        Button("Hide") { droplet.send(.hide) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                    .disabled(droplet.availability == .notInstalled)
                }
                DropletSettingsDivider()
                DropletControlRow(
                    title: "Open",
                    infoTip: "The Punkto Bar lists the hidden apps below the menu bar, when it's on in Punkto. The panel is where you choose what Punkto hides."
                ) {
                    HStack(spacing: DroppySpacing.sm) {
                        Button("Bar") { droplet.send(.bar) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        Button("Panel") { droplet.send(.panel) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                    .disabled(droplet.availability == .notInstalled)
                }
                DropletSettingsDivider()
                DropletControlRow(
                    title: "Keyboard shortcuts",
                    infoTip: "Record them in Droppy's Settings, on the Shortcuts page: one shows or hides the hidden apps, one opens the Punkto Bar and one Punkto's panel."
                ) {
                    DropletValuePill(text: "Droppy › Shortcuts")
                }
            }
        }
        .onAppear { droplet.refreshAvailability() }
    }
}
