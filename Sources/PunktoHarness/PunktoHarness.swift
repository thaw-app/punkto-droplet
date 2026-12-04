//
//  PunktoHarness.swift
//
//  Run with: droppykit run
//
//  Not named main.swift on purpose: Swift treats that name as top-level code,
//  which cannot coexist with @main.
//

import DroppyKit
import DroppyKitHarness
import Punkto

@main
struct PunktoHarness {
    @MainActor
    static func main() {
        // No Punkto answers the harness, so a sample one does: the droplet's own requests and
        // reply handling run, and the shots show a Punkto Bar's worth of apps.
        let punkto = SamplePunkto()
        let droplet = PunktoDroplet(link: punkto.link)
        punkto.droplet = droplet
        DropletHarness.run(droplet)
    }
}
