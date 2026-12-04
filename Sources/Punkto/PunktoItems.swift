//
//  PunktoItems.swift
//  Punkto
//
//  The apps Punkto hides, on the shelf and in a notch takeover, in the Punkto Bar's place.
//  The punkto:// requests and their replies are in PunktoDroplet.swift.
//

import AppKit
import DroppyKit
import SwiftUI

/// One hidden item, as `punkto://get-items` lists it.
struct PunktoItem: Identifiable, Equatable, Decodable {
    let id: String
    let name: String
    let bundleId: String?
    /// The SF Symbol of one of macOS's own items, which has no app to take an icon from.
    let symbol: String?
}

/// Where the droplet's punkto:// links go and its replies come back, in place of the Punkto on
/// this Mac. The harness passes one that answers from its sample apps.
public struct PunktoLink {
    let callbackBase: URL
    /// How long a reply may take before the droplet says Punkto did not answer.
    let replyTimeout: Duration
    let open: @MainActor (URL) -> Void

    public init(callbackBase: URL, replyTimeout: Duration = PunktoDroplet.replyTimeout, open: @escaping @MainActor (URL) -> Void) {
        self.callbackBase = callbackBase
        self.replyTimeout = replyTimeout
        self.open = open
    }
}

/// Where the list stands.
enum PunktoItemsStatus: Equatable {
    /// Not asked: Punkto isn't running.
    case idle
    case loading
    case loaded
    /// Punkto got the request and sent nothing back, as a Punkto from before the list does.
    case noReply
}

extension PunktoDroplet {
    /// The most lines a message takes, which the widget's declared heights leave room for.
    static let messageLineLimit = 3

    /// What stands where the items go when there are none to show.
    var message: String? {
        switch availability {
        case .notInstalled: return "Punkto is not installed."
        case .installed: return "Punkto is not running."
        case .running: break
        }
        switch itemsStatus {
        case .noReply: return "This Punkto can't list its hidden apps. Update Punkto to see them here."
        case .loaded: return items.isEmpty ? "Punkto hides nothing right now." : nil
        case .idle, .loading: return items.isEmpty ? "Asking Punkto…" : nil
        }
    }

    /// The button under the message, for the two a click can fix.
    var messageAction: (title: String, run: @MainActor () -> Void)? {
        switch availability {
        case .notInstalled: ("Get Punkto", { [weak self] in self?.getPunkto() })
        case .installed: ("Open Punkto", { [weak self] in self?.send(.panel) })
        case .running: nil
        }
    }

    var showsItems: Bool { message == nil }
}

// MARK: - URLs

extension PunktoDroplet: DropletURLHandling {
    /// `droppy://droplet/punkto/show` opens the takeover, for a script or another app.
    /// Everything else is one of Punkto's replies.
    public func handle(_ request: DropletURLRequest) {
        if request.path == "show" {
            showInNotch()
        } else {
            receive(request)
        }
    }
}

// MARK: - Notch takeover

extension PunktoDroplet: ExpandedSurfaceProviding {
    public var expandedSurfaces: [ExpandedSurfaceDescriptor] {
        [ExpandedSurfaceDescriptor(id: Self.surfaceID, title: "Punkto", systemImage: Self.symbol, suppresses: [.shelfWidgets])]
    }

    /// As wide as the items need, the way the Punkto Bar is, and a second row once the display
    /// has no more room. With no items the host's standard size holds the message.
    public func expandedSurfaceSize(_ id: ExpandedSurfaceID, fitting proposal: ExpandedSurfaceSizeProposal) -> CGSize? {
        guard showsItems else { return nil }
        let padding = 2 * PunktoItemTile.surfacePadding
        let size = PunktoItemsFlow.size(of: items.count, fitting: proposal.maximumSize.width - padding)
        return CGSize(width: max(size.width + padding, proposal.standardSize.width), height: size.height + padding)
    }

    public func makeExpandedSurfaceView(_ id: ExpandedSurfaceID, context: ExpandedSurfaceContext) -> AnyView {
        AnyView(
            ExpandedSurfaceBox(context: context) {
                PunktoItemsContent(droplet: self, wraps: true, closesOnOpen: true)
                    .padding(PunktoItemTile.surfacePadding)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        )
    }
}

// MARK: - Shelf widget

extension PunktoDroplet: ShelfWidgetCompositionProviding {
    /// The widest the shelf opens for the items alone: most of the narrowest display, and no less
    /// than the smallest MacBook display has room for. More items than that take another row.
    static var widestSoloCard: CGFloat { max(760, 0.6 * narrowestDisplay) }
    /// Droppy's clearance on both sides of a solo card under a notch.
    static let soloInsets = 2 * DroppySpacing.sm
    /// The widest a card asks for in a row with other widgets, which leaves them their share of
    /// the display; more items take another row there too.
    static var widestRowCard: CGFloat { max(560, 0.35 * narrowestDisplay) }
    /// The shelf opens on whichever display the pointer is on, so the narrowest one sets the limit.
    private static var narrowestDisplay: CGFloat { NSScreen.screens.map(\.frame.width).min() ?? 0 }
    /// The narrowest card in a row, which the header's buttons and a message's lines still fit in.
    static let narrowestRowCard: CGFloat = 210

    /// Read again whenever the items change, so the shelf hugs the row.
    public var widgetDescriptors: [ShelfWidgetDescriptor] {
        let single = DroppyWidgetMetrics.single
        let split = DroppyWidgetMetrics.split
        var card = CGSize(width: 420, height: messageHeight(in: single))
        // In a row the card asks for the width its items need as well, and no less: Droppy's default
        // slot is the narrowest one, which cuts a menu bar's worth of items off.
        var slot = CGSize(width: Self.narrowestRowCard, height: messageHeight(in: split))
        if showsItems {
            let narrowest = DroppyShellMetrics.shelfMinimumSoloCardWidth(usesNotchStyle: true)
            let solo = PunktoItemsFlow.size(of: items.count, fitting: Self.widestSoloCard - Self.soloInsets)
            card = CGSize(width: max(solo.width + Self.soloInsets, narrowest), height: solo.height)
            let row = PunktoItemsFlow.size(of: items.count, fitting: Self.widestRowCard)
            slot = CGSize(width: max(row.width, Self.narrowestRowCard), height: row.height)
        }
        return [
            ShelfWidgetDescriptor(
                id: "punkto",
                title: "Punkto",
                systemImage: Self.symbol,
                layoutTraits: ShelfWidgetLayoutTraits(
                    single: ShelfWidgetModeSize(width: card.width, contentHeight: single.headerHeight + single.sectionSpacing + card.height),
                    split: ShelfWidgetModeSize(width: slot.width, contentHeight: split.headerHeight + split.sectionSpacing + slot.height),
                    splitMinimumWidth: slot.width,
                    header: .standard
                )
            )
        ]
    }

    public func makeWidgetContent(_ id: ShelfWidgetID, layout: ShelfWidgetLayout) -> AnyView {
        AnyView(PunktoWidget(droplet: self))
    }

    public func makeWidgetSettingsPopover(_ id: ShelfWidgetID) -> AnyView? { nil }

    /// What a message takes under the header: its lines, and the button under the ones that have it.
    private func messageHeight(in metrics: DroppyWidgetMetrics) -> CGFloat {
        let lines = CGFloat(Self.messageLineLimit) * (metrics.bodyTextSize + 3)
        return messageAction == nil ? lines : lines + DroppySpacing.sm + metrics.controlSize
    }
}

// MARK: - Layout

/// One item's tile: its app's icon at the height of the menu bar's items, with room around it
/// for the pointer.
enum PunktoItemTile {
    static let icon: CGFloat = 22
    static let inset = DroppySpacing.xs
    static let gap: CGFloat = 2
    static let side = icon + 2 * inset
    static let surfacePadding = DroppySpacing.md
}

/// The tiles left to right, in as many centred rows as the width needs. The sizes the droplet
/// declares and the layout that places the tiles both come from `perRow`.
struct PunktoItemsFlow: Layout {
    /// How many tiles a row takes: as few rows as `width` allows, evened out so the last one
    /// isn't left with a tile or two.
    static func perRow(of count: Int, fitting width: CGFloat) -> Int {
        guard count > 0 else { return 0 }
        let step = PunktoItemTile.side + PunktoItemTile.gap
        let most = max(1, Int((width + PunktoItemTile.gap) / step))
        let rows = (count + most - 1) / most
        return (count + rows - 1) / rows
    }

    /// The box the rows take.
    static func size(of count: Int, fitting width: CGFloat) -> CGSize {
        let perRow = perRow(of: count, fitting: width)
        guard perRow > 0 else { return .zero }
        let rows = (count + perRow - 1) / perRow
        return CGSize(width: length(of: perRow), height: length(of: rows))
    }

    private static func length(of tiles: Int) -> CGFloat {
        CGFloat(tiles) * PunktoItemTile.side + CGFloat(tiles - 1) * PunktoItemTile.gap
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        Self.size(of: subviews.count, fitting: proposal.width ?? .infinity)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let perRow = Self.perRow(of: subviews.count, fitting: bounds.width)
        guard perRow > 0 else { return }
        let step = PunktoItemTile.side + PunktoItemTile.gap
        for (index, subview) in subviews.enumerated() {
            let row = index / perRow
            let inRow = min(perRow, subviews.count - row * perRow)
            let x = bounds.midX - Self.length(of: inRow) / 2 + CGFloat(index % perRow) * step
            subview.place(
                at: CGPoint(x: x, y: bounds.minY + CGFloat(row) * step),
                proposal: ProposedViewSize(width: PunktoItemTile.side, height: PunktoItemTile.side)
            )
        }
    }
}

// MARK: - Views

private struct PunktoWidget: View {
    @ObservedObject var droplet: PunktoDroplet

    var body: some View {
        ShelfWidgetScaffold("Punkto", systemImage: PunktoDroplet.symbol) {
            Button("Show or hide", systemImage: "eye") {
                droplet.send(.toggle)
            }
            .labelStyle(.iconOnly)
            .help("Show the hidden apps on the menu bar, or hide them again")
            Button("Panel", systemImage: "slider.horizontal.3") {
                droplet.send(.panel)
            }
            .labelStyle(.iconOnly)
            .help("Open the panel where you choose what Punkto hides")
            Button("Show in the notch", systemImage: "rectangle.topthird.inset.filled") {
                droplet.showInNotch()
            }
            .labelStyle(.iconOnly)
            .help("Show the hidden apps in the notch")
        } content: {
            // Either way the card asks for the width the items need and wraps only past its widest.
            // A slot in a row can still come out narrower, so there the items can fall back to scrolling.
            DropletWidgetComposition {
                PunktoItemsContent(droplet: droplet, wraps: true, closesOnOpen: false)
            } split: {
                PunktoItemsContent(droplet: droplet, wraps: false, closesOnOpen: false)
            }
        }
        .onAppear {
            droplet.refreshAvailability()
            droplet.refreshItems()
        }
    }
}

/// The hidden apps as the Punkto Bar draws them, or why there are none.
private struct PunktoItemsContent: View {
    @ObservedObject var droplet: PunktoDroplet
    /// Whether the card is sure to be the size the items asked for. A slot in a row can come out
    /// smaller, and then the items scroll sideways in one row.
    let wraps: Bool
    /// Whether a click takes the notch takeover down, as it closes the Punkto Bar.
    let closesOnOpen: Bool

    var body: some View {
        if let message = droplet.message {
            VStack(alignment: .leading, spacing: DroppySpacing.sm) {
                Text(message)
                    .lineLimit(PunktoDroplet.messageLineLimit)
                    .fixedSize(horizontal: false, vertical: true)
                if let action = droplet.messageAction {
                    Button(action.title, action: action.run)
                }
            }
        } else if wraps {
            PunktoItemsFlow { tiles }
                .frame(maxWidth: .infinity)
        } else {
            ViewThatFits(in: .vertical) {
                PunktoItemsFlow { tiles }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: PunktoItemTile.gap) { tiles }
                }
                .droppyScrollEdgeFade(.horizontal)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var tiles: some View {
        ForEach(droplet.items) { item in
            PunktoItemButton(item: item, icon: droplet.icon(for: item)) {
                droplet.openItem(item, closingTakeover: closesOnOpen)
            }
        }
    }
}

private struct PunktoItemButton: View {
    let item: PunktoItem
    let icon: NSImage?
    let open: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: open) {
            Group {
                if let icon {
                    Image(nsImage: icon)
                        .renderingMode(item.symbol == nil ? .original : .template)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                } else {
                    Image(systemName: "app.dashed")
                }
            }
            .frame(width: PunktoItemTile.icon, height: PunktoItemTile.icon)
            .padding(PunktoItemTile.inset)
            .background(
                RoundedRectangle(cornerRadius: DroppyRadius.xs, style: .continuous)
                    .fill(.white.opacity(isHovered ? 0.12 : 0))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(item.name)
        .accessibilityLabel(item.name)
    }
}
