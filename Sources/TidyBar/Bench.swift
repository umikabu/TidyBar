// Development tool, left out of releases: build with TIDYBAR_TOOLS=1.
#if TIDYBAR_TOOLS
import AppKit
import TidyCore

/// Measures the real menu bar with a test app: `open TidyBar.app --args --bench <bundle ID>`.
@MainActor
enum Bench {
    /// `open -n TidyBar.app --args --state <bundle ID>`: logs how macOS has the app now, changing nothing.
    static func stateIfAsked() -> Bool {
        let args = CommandLine.arguments
        guard let index = args.firstIndex(of: "--state"), args.indices.contains(index + 1) else { return false }
        let id = args[index + 1]
        if !args.contains("--no-bookmark") { ListFileAccess.restore() }
        let engine = AppModel.shared.engine
        engine.refresh()
        let entry = engine.entries.first { $0.bundleID == id }
        let pid = NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.processIdentifier
        let drawn = pid.flatMap { pid in StatusItems.items(pid: pid).first.map { StatusItems.isDrawn($0, pid: pid) != nil } }
        let off = engine.entries.filter { !$0.isAllowed }.map(\.bundleID).sorted().joined(separator: " ")
        let line =
            "status \(engine.status) allowed \(entry.map { "\($0.isAllowed)" } ?? "unlisted") "
            + "listed \(entry?.listsItself ?? false) running \(pid != nil) "
            + "drawn \(drawn.map { "\($0)" } ?? "no item") off [\(off)]"
        let url = URL(fileURLWithPath: NSHomeDirectory()).appending(path: "Library/Logs/TidyBar-bench.log")
        try? line.write(to: url, atomically: true, encoding: .utf8)
        return true
    }

    static func runIfAsked(_ model: AppModel) {
        let args = CommandLine.arguments
        if let index = args.firstIndex(of: "--click"), args.indices.contains(index + 1) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { model.open(args[index + 1]) }
        }
        guard let index = args.firstIndex(of: "--bench"), args.indices.contains(index + 1) else { return }
        let id = args[index + 1]
        let url = URL(fileURLWithPath: NSHomeDirectory()).appending(path: "Library/Logs/TidyBar-bench.log")
        Task {
            var lines = ["status \(model.status) trusted \(Trust.isTrusted) entries \(model.engine.entries.count)"]
            func save() { try? lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8) }
            save()
            guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: id).first?.processIdentifier
            else { lines.append("not running"); save(); return }
            lines.append("listed \(model.engine.entries.contains { $0.bundleID == id })")
            if args.contains("--open") {
                let others = model.layout.hidden.union(model.layout.alwaysHidden)
                model.engine.apply(hidden: others.union([id]))
                try? await Task.sleep(for: .seconds(1.5))
                let items = StatusItems.items(pid: pid)
                let start = Date()
                let menu = items.first.flatMap(StatusItems.menu)
                lines.append("hidden items \(items.count), menu entries \(menu?.count ?? 0) in \(Int(Date().timeIntervalSince(start) * 1000)) ms")
                if let entry = menu?.first {
                    lines.append("pressed entry: \(StatusItems.press(entry.element, timeout: 2))")
                } else if let item = items.first {
                    let before = StatusItems.windows(of: pid)
                    lines.append("pressed item: \(StatusItems.press(item, timeout: 2))")
                    lines.append("new windows: \(StatusItems.waitForNewWindow(of: pid, since: before, timeout: 1).count)")
                }
                model.engine.apply(hidden: others)
                lines.append("done")
                save()
                return
            }
            for round in 1...8 {
                for hide in [true, false] {
                    let start = Date()
                    let outcome = model.engine.apply(
                        hidden: hide ? model.layout.hidden.union(model.layout.alwaysHidden).union([id])
                            : model.layout.hidden.union(model.layout.alwaysHidden))
                    let written = Date().timeIntervalSince(start)
                    let seen = await Task.detached { () -> TimeInterval? in
                        while Date().timeIntervalSince(start) < 6 {
                            let drawn = StatusItems.items(pid: pid).first
                                .flatMap { StatusItems.isDrawn($0, pid: pid) } != nil
                            if drawn != hide { return Date().timeIntervalSince(start) }
                            usleep(15_000)
                        }
                        return nil
                    }.value
                    lines.append(
                        "\(round) \(hide ? "hide" : "show") \(outcome.status) write \(Int(written * 1000)) ms, applied "
                            + (seen.map { "\(Int($0 * 1000)) ms" } ?? "NEVER"))
                    save()
                    try? await Task.sleep(for: .seconds(1))
                }
            }
            lines.append("done")
            save()
        }
    }
}
#endif
