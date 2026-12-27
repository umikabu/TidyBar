import AppKit

let app = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
app.delegate = delegate
app.setActivationPolicy(.accessory)
#if TIDYBAR_TOOLS
if MainActor.assumeIsolated({ Snapshots.runIfAsked() || Bench.stateIfAsked() }) { exit(0) }
#endif
app.run()
