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
                guard Self.isPunkto(app?.bundleIdentifier) else { return }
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

    /// True for Punkto and for another build of it, which appends one component, such as `.debug`.
    nonisolated static func isPunkto(_ bundleIdentifier: String?) -> Bool {
        guard let bundleIdentifier else { return false }
        if bundleIdentifier == Self.bundleIdentifier { return true }
        guard bundleIdentifier.hasPrefix(Self.bundleIdentifier + ".") else { return false }
        return !bundleIdentifier.dropFirst(Self.bundleIdentifier.count + 1).contains(".")
    }

    /// The running Punkto: the release build first, or else another build of it.
    private static var runningPunkto: NSRunningApplication? {
        let copies = NSWorkspace.shared.runningApplications.filter { isPunkto($0.bundleIdentifier) }
        return copies.first { $0.bundleIdentifier == Self.bundleIdentifier } ?? copies.first
    }

    /// Reads whether Punkto is installed and running.
    public func refreshAvailability() {
        let next: PunktoAvailability
        if Self.runningPunkto != nil {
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
        // The copy that is running, so a request never starts a second one, or else the installed one.
        let punkto = Self.runningPunkto?.bundleURL
            ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleIdentifier)
        guard let punkto else {
            getPunkto()
            return
        }
        // Droppy's workspace service opens only http, https, mailto and file, so punkto:// goes
        // through NSWorkspace, as the Thaw droplet does for thaw://. Punkto stays in the background.
        // The link is handed to that copy: macOS may give a bare punkto:// link to another
        // app that takes the scheme, such as a Punkto Debug build that isn't running.
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.open([request.url], withApplicationAt: punkto, configuration: configuration) { [weak self] _, error in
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
                    contentHeight: .fixed(PunktoWidget.cardHeight)
                )
            )
        ]
    }

    public func makeWidgetView(_ id: ShelfWidgetID, context: ShelfWidgetContext) -> AnyView {
        AnyView(PunktoWidget(droplet: self, context: context))
    }

    public func makeWidgetSettingsPopover(_ id: ShelfWidgetID) -> AnyView? { nil }
}

/// One of Punkto's requests as a button on the shelf.
private struct PunktoAction: Identifiable {
    let request: PunktoRequest
    let title: String
    let symbol: String
    let help: String

    var id: String { request.rawValue }

    /// The settings page's four, in its order.
    static let all = [
        PunktoAction(request: .show, title: "Show hidden apps", symbol: "eye", help: "Shows the apps Punkto hid"),
        PunktoAction(request: .hide, title: "Hide them again", symbol: "eye.slash", help: "Hides the apps Punkto showed"),
        PunktoAction(
            request: .bar,
            title: "Punkto Bar",
            symbol: "menubar.rectangle",
            help: "Opens or closes the bar that lists the hidden apps, when it's on in Punkto"
        ),
        PunktoAction(
            request: .panel,
            title: "Punkto's panel",
            symbol: "slider.horizontal.3",
            help: "Opens the panel where you choose what Punkto hides"
        ),
    ]
}

/// Punkto's requests as a grid of buttons, the Thaw droplet's shape: two columns alone on
/// the shelf, and one column that scrolls beside another widget.
private struct PunktoWidget: View {
    static let spacing = DroppySpacing.sm

    /// The card fits the rows it shows alone on the shelf.
    static var cardHeight: CGFloat {
        let rows = (PunktoAction.all.count + 1) / 2
        let insets = ShelfWidgetContext(availableSize: .zero, surface: .builtInNotch).contentInsets
        return CGFloat(rows) * DroppyWashSize.solo + CGFloat(rows - 1) * spacing + insets.top + insets.bottom
    }

    @ObservedObject var droplet: PunktoDroplet
    let context: ShelfWidgetContext

    /// White on the notch; the system's label colours where the host asks for adaptive text.
    private var primaryText: Color {
        context.usesAdaptiveForegrounds ? AdaptiveColors.primaryTextAuto : AdaptiveColors.notchSurfacePrimaryText
    }

    var body: some View {
        Group {
            if droplet.availability == .notInstalled {
                notInstalled
            } else {
                actions
            }
        }
        .padding(context.contentInsets)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { droplet.refreshAvailability() }
    }

    private var actions: some View {
        let column = GridItem(.flexible(), spacing: Self.spacing)
        return ScrollView(.vertical, showsIndicators: false) {
            LazyVGrid(columns: context.isCompact ? [column] : [column, column], spacing: Self.spacing) {
                ForEach(PunktoAction.all) { action in
                    Button {
                        droplet.send(action.request)
                    } label: {
                        HStack(spacing: DroppySpacing.sm) {
                            Image(systemName: action.symbol)
                            Text(action.title)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                    }
                    .buttonStyle(DroppyWashPillButtonStyle(
                        height: context.isCompact ? DroppyWashSize.paired : DroppyWashSize.solo,
                        tone: .neutral,
                        fillsWidth: true,
                        usesAdaptiveForegrounds: context.usesAdaptiveForegrounds
                    ))
                    .help(action.help)
                }
            }
        }
        .scrollDisabled(!context.isCompact)
    }

    private var notInstalled: some View {
        VStack(alignment: .leading, spacing: DroppySpacing.sm) {
            Text("Punkto is not installed")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(primaryText)
            Spacer(minLength: 0)
            Button("Get Punkto") { droplet.getPunkto() }
                .buttonStyle(DroppyWashPillButtonStyle(
                    height: context.washControlSize,
                    tone: .accent(.accentColor),
                    usesAdaptiveForegrounds: context.usesAdaptiveForegrounds
                ))
        }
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
