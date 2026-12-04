//
//  SamplePunkto.swift
//

import AppKit
import DroppyKit
import Punkto

/// A stand-in for Punkto: it answers get-items the way Punkto does, with apps every Mac has.
/// `PUNKTO_SAMPLES` sets how many (default 9), or `silent` for a Punkto that never answers.
@MainActor
final class SamplePunkto {
    weak var droplet: PunktoDroplet?

    private static let callbackBase = URL(string: "droppy-harness://droplet/punkto")!
    private static let apps: [(name: String, bundleID: String?, symbol: String?)] = [
        ("Wi-Fi", nil, "wifi"),
        ("Safari", "com.apple.Safari", nil),
        ("Music", "com.apple.Music", nil),
        ("Notes", "com.apple.Notes", nil),
        ("Sound", nil, "speaker.wave.2.fill"),
        ("Calendar", "com.apple.iCal", nil),
        ("Mail", "com.apple.mail", nil),
        ("Maps", "com.apple.Maps", nil),
        ("Reminders", "com.apple.reminders", nil),
    ]

    private let samples = ProcessInfo.processInfo.environment["PUNKTO_SAMPLES"]
    private var count: Int { samples.flatMap(Int.init) ?? 9 }

    var link: PunktoLink {
        guard samples != "silent" else {
            return PunktoLink(callbackBase: Self.callbackBase, replyTimeout: .zero) { _ in }
        }
        return PunktoLink(callbackBase: Self.callbackBase) { [weak self] url in self?.answer(url) }
    }

    private func answer(_ url: URL) {
        let query = Dictionary(
            (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") },
            uniquingKeysWith: { first, _ in first }
        )
        guard url.host == "get-items", let requestID = query["requestId"],
              let callback = query["callback"].flatMap(URL.init(string:))
        else { return }
        let items = (0 ..< count).map { index in
            let app = Self.apps[index % Self.apps.count]
            var item = ["id": "sample-\(index)", "name": app.name, "section": "hidden"]
            item["bundleId"] = app.bundleID
            item["symbol"] = app.symbol
            return item
        }
        let reply: [String: Any] = [
            "requestId": requestID, "operation": "get-items", "status": "success",
            "data": ["version": 1, "hasFoundItems": true, "items": items] as [String: Any],
        ]
        guard let json = try? JSONSerialization.data(withJSONObject: reply) else { return }
        droplet?.handle(DropletURLRequest(
            url: callback,
            dropletID: "punkto",
            path: callback.lastPathComponent,
            query: ["requestId": requestID, "data": String(decoding: json, as: UTF8.self)]
        ))
    }
}
