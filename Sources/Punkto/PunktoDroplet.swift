//
//  PunktoDroplet.swift
//  Punkto
//
//  A companion for Punkto, the menu bar app: it lists the apps Punkto hid on the
//  shelf and in the notch, the way the Punkto Bar does below the menu bar, shows and
//  hides them, and opens Punkto's panel. Punkto does the hiding; this droplet only
//  sends it the punkto:// requests it takes from any app.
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
    static let surfaceID: ExpandedSurfaceID = "items"
    /// Punkto says the list changed under its own bundle identifier, so a debug build has its own name.
    static let itemsChanged = ["org.thaw.punkto.itemsChanged", "org.thaw.punkto.debug.itemsChanged"].map { Notification.Name($0) }
    /// The most a reply may weigh.
    static let payloadLimit = 512 * 1024
    public nonisolated static let replyTimeout: Duration = .seconds(5)

    @Published public private(set) var availability: PunktoAvailability = .notInstalled
    @Published private(set) var items: [PunktoItem] = []
    @Published private(set) var itemsStatus: PunktoItemsStatus = .idle

    private let link: PunktoLink?
    private var host: DropletHost?
    private var observers: [NSObjectProtocol] = []
    private var changeObservers: [NSObjectProtocol] = []
    /// The list request still waiting for its reply.
    private var pending: String?
    private var timeout: Task<Void, Never>?
    private var icons: [String: NSImage] = [:]

    public init(link: PunktoLink? = nil) {
        self.link = link
        super.init()
    }

    public func activate(host: DropletHost) throws {
        self.host = host
        refreshAvailability()

        // Follow Punkto starting and quitting, so the status and the list stay current.
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard Self.isPunkto(app?.bundleIdentifier) else { return }
                MainActor.assumeIsolated {
                    self?.refreshAvailability()
                    self?.refreshItems()
                }
            })
        }
        // Punkto says when its list of hidden apps changed.
        for name in Self.itemsChanged {
            changeObservers.append(DistributedNotificationCenter.default().addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshItems() }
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
        host.shortcuts.register(id: "notch", title: "Show Punkto's hidden apps in the notch", defaultShortcut: nil) { [weak self] in
            self?.showInNotch()
        }
        refreshItems()
    }

    public func deactivate() {
        // Everything activate() started stops here. The host unregisters the shortcuts.
        let center = NSWorkspace.shared.notificationCenter
        observers.forEach(center.removeObserver)
        observers = []
        changeObservers.forEach(DistributedNotificationCenter.default().removeObserver)
        changeObservers = []
        timeout?.cancel()
        timeout = nil
        pending = nil
        host?.notchSurface.dismissExpandedSurface(Self.surfaceID)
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
        if link != nil || Self.runningPunkto != nil {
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
        open(request.url, with: punkto)
    }

    /// Droppy's workspace service opens only http, https, mailto and file, so punkto:// goes through
    /// NSWorkspace. The link is handed to that copy: macOS may give a bare one to another build.
    private func open(_ url: URL, with punkto: URL, playsFeedback: Bool = true) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        NSWorkspace.shared.open([url], withApplicationAt: punkto, configuration: configuration) { [weak self] _, error in
            Task { @MainActor [weak self] in
                guard let host = self?.host else { return }
                if let error {
                    host.log.error("Could not open punkto://\(url.host ?? ""): \(error.localizedDescription)")
                    host.feedback.play(.failure)
                } else if playsFeedback {
                    host.feedback.play(.tick)
                }
            }
        }
    }

    // MARK: Hidden apps

    /// Asks Punkto for the apps it hides. Only a running Punkto is asked: a list is no reason to start it.
    func refreshItems() {
        guard link != nil || Self.runningPunkto != nil else {
            items = []
            itemsStatus = .idle
            pending = nil
            return
        }
        guard let base = link?.callbackBase ?? host?.environment.dropletCallbackURL else { return }
        let requestID = UUID().uuidString
        pending = requestID
        if items.isEmpty, itemsStatus != .noReply { itemsStatus = .loading }
        ask("get-items", queryItems: [
            URLQueryItem(name: "callback", value: base.appendingPathComponent("items").absoluteString),
            URLQueryItem(name: "requestId", value: requestID),
        ])
        timeout?.cancel()
        timeout = Task { [weak self] in
            do { try await Task.sleep(for: self?.link?.replyTimeout ?? Self.replyTimeout) } catch { return }
            guard let self, self.pending == requestID else { return }
            self.pending = nil
            self.items = []
            self.itemsStatus = .noReply
        }
    }

    /// Opens the item the way a click in the Punkto Bar does.
    func openItem(_ item: PunktoItem, closingTakeover: Bool = false) {
        ask("open-item", queryItems: [URLQueryItem(name: "id", value: item.id)])
        host?.feedback.play(.tick)
        if closingTakeover { host?.notchSurface.dismissExpandedSurface(Self.surfaceID) }
    }

    /// Takes the notch over with the hidden apps, the way the Punkto Bar opens below the menu bar.
    func showInNotch() {
        refreshItems()
        host?.notchSurface.presentExpandedSurface(
            ExpandedSurfacePresentationRequest(surfaceID: Self.surfaceID, opensShelf: true)
        )
    }

    /// The item's picture, as the Punkto Bar draws it: its app's icon, or the symbol of one of macOS's own items.
    func icon(for item: PunktoItem) -> NSImage? {
        if let symbol = item.symbol {
            return NSImage(systemSymbolName: symbol, accessibilityDescription: item.name)
        }
        guard let bundleID = item.bundleId else { return nil }
        if let icon = icons[bundleID] { return icon }
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: app.path)
        icons[bundleID] = icon
        return icon
    }

    private func ask(_ operation: String, queryItems: [URLQueryItem]) {
        var components = URLComponents()
        components.scheme = "punkto"
        components.host = operation
        components.queryItems = queryItems
        guard let url = components.url else { return }
        if let link {
            link.open(url)
        } else if let punkto = Self.runningPunkto?.bundleURL {
            open(url, with: punkto, playsFeedback: false)
        }
    }

    private struct ItemList: Decodable {
        let items: [PunktoItem]
    }

    /// Punkto's reply: `droppy://droplet/punkto/items?data=<json>`. Untrusted input: only the
    /// request this droplet made last is read, and only up to the bound.
    func receive(_ request: DropletURLRequest) {
        guard let payload = request.query["data"], payload.utf8.count <= Self.payloadLimit,
              let root = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any],
              let requestID = root["requestId"] as? String, requestID == pending
        else { return }
        pending = nil
        guard root["status"] as? String == "success",
              let body = root["data"] as? [String: Any],
              let data = try? JSONSerialization.data(withJSONObject: body),
              let list = try? JSONDecoder().decode(ItemList.self, from: data)
        else {
            items = []
            itemsStatus = .noReply
            return
        }
        items = list.items
        itemsStatus = .loaded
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
                    infoTip: "The notch lists the hidden apps the way the Punkto Bar does below the menu bar, which needs it on in Punkto. The panel is where you choose what Punkto hides."
                ) {
                    HStack(spacing: DroppySpacing.sm) {
                        Button("Notch") { droplet.showInNotch() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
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
                    infoTip: "Record them in Droppy's Settings, on the Shortcuts page: one shows or hides the hidden apps, one lists them in the notch, one opens the Punkto Bar and one Punkto's panel."
                ) {
                    DropletValuePill(text: "Droppy › Shortcuts")
                }
            }
        }
        .onAppear { droplet.refreshAvailability() }
    }
}
