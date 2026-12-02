import AppKit
import CoreServices

// Keeps a launcher from starting a second Claude on a data directory that a running one uses; see docs/instances.md.

/// The running Claude process that uses `dataDir`: the last-active one, or else the oldest. Nil when there is none.
func claudeProcess(usingDataDir dataDir: String) -> Int32? {
    let instance = discoverInstances().first { $0.userDataDir == dataDir } ?? Instance(name: dataDir, bundlePath: "", userDataDir: dataDir)
    return linkTarget(instance.name, running: runningInstances([instance]), lastActive: load(LastActive.self, from: lastActiveURL))
}

/// The `bring-forward` role, which a launcher execs when its instance already runs: activates the instance and asks it
/// to reopen its window, as a click on a running app's Dock tile does, then exits. Runs an NSApplication because macOS
/// 14 and later let only the active app, which the launcher's process becomes, hand activation to another one.
@MainActor
func runBringForward(dataDir: String) -> Never {
    if isatty(STDERR_FILENO) == 0 { redirectOutputToLog() }  // LaunchServices points stderr at /dev/null
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = BringForward(dataDir: dataDir)
    app.delegate = delegate
    app.run()
    exit(0)
}

@MainActor
private final class BringForward: NSObject, NSApplicationDelegate {
    let dataDir: String
    init(dataDir: String) { self.dataDir = dataDir }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let pid = claudeProcess(usingDataDir: dataDir), let target = NSRunningApplication(processIdentifier: pid) else {
            log("error: the Claude that used \(dataDir) quit before it could be brought forward; open the instance again")
            exit(1)
        }
        NSApp.activate(ignoringOtherApps: true)
        if #available(macOS 14, *) { NSApp.yieldActivation(to: target) }
        target.unhide()
        let accepted = target.activate(options: [.activateAllWindows])
        let reopened = sendReopen(to: pid)
        log("\(dataDir) is already in use by pid \(pid); brought it forward instead of launching a second Claude (activation \(accepted ? "accepted" : "refused"), reopen \(reopened ? "sent" : "not sent"))")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { exit(0) }  // activation is handed over asynchronously
    }
}

/// Sends the Apple Event that the Dock sends to a running app when its tile is clicked, and returns whether it was sent.
/// Never shows the Automation prompt: without a grant it sends nothing.
private func sendReopen(to pid: Int32) -> Bool {
    let target = NSAppleEventDescriptor(processIdentifier: pid)
    let eventClass = AEEventClass(kCoreEventClass), eventID = AEEventID(kAEReopenApplication)
    guard AEDeterminePermissionToAutomateTarget(target.aeDesc, eventClass, eventID, false) == noErr else { return false }
    let event = NSAppleEventDescriptor(eventClass: eventClass, eventID: eventID, targetDescriptor: target,
                                       returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
    return (try? event.sendEvent(options: [.noReply], timeout: 5)) != nil
}

/// The Claude Keeper executable that launchers call: this app's, or the installed one's when this is a bare binary.
var launcherKeeperExecutable: String {
    let own = Bundle.main.bundleURL.pathExtension == "app" ? Bundle.main.executablePath : nil
    return own ?? "/Applications/Claude Keeper.app/Contents/MacOS/ClaudeKeeper"
}

/// Rewrites the script of every Claude Keeper launcher whose script differs from what this version writes: launchers
/// from 0.5.0 have no guard, and a moved Claude Keeper has another path. The agent calls it when it starts.
func updateLaunchers(in directories: [String] = applicationDirs, keeper: String = launcherKeeperExecutable) {
    for dir in directories {
        for entry in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] where entry.hasSuffix(".app") {
            let path = dir + "/" + entry
            do {
                guard try updateLauncher(at: path, keeper: keeper) else { continue }
                let status = LSRegisterURL(URL(fileURLWithPath: path) as CFURL, true)
                guard status == noErr else { log("warning: \(LauncherError.registerFailed(path: path, status: status))"); continue }
                log("updated the launcher \(path)")
            }
            catch { log("error: could not update the launcher \(path), so opening it can start a second Claude on its data; move it to the Trash and add the instance again under the same name, which keeps its data: \(error)") }
        }
    }
}

/// Returns whether the launcher at `path` needed a new script and got it. Leaves any other app alone. Signs and
/// verifies a copy on the same volume and swaps it in, so a failure leaves the old launcher working.
func updateLauncher(at path: String, keeper: String) throws -> Bool {
    let fm = FileManager.default
    guard let info = NSDictionary(contentsOfFile: path + "/Contents/Info.plist") as? [String: Any],
          (info["CFBundleIdentifier"] as? String)?.hasPrefix(launcherBundleIDPrefix) == true,
          let dataDir = info[launcherDataDirKey] as? String, let executable = info[launcherExecutableKey] as? String else { return false }
    let script = Data(launcherScript(executable: executable, dataDir: dataDir, keeper: keeper).utf8)
    guard fm.contents(atPath: path + "/Contents/MacOS/launcher") != script else { return false }
    let target = URL(fileURLWithPath: path)
    let scratch = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true)
    defer { try? fm.removeItem(at: scratch) }
    let staged = scratch.appendingPathComponent(target.lastPathComponent)
    try fm.copyItem(at: target, to: staged)
    let launcher = staged.appendingPathComponent("Contents/MacOS/launcher")
    try script.write(to: launcher)
    try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: launcher.path)
    try signLauncher(staged)
    _ = try fm.replaceItemAt(target, withItemAt: staged)
    return true
}

// MARK: - Self test

func launcherGuardSelftest() -> Int {
    var failures = 0
    func check<T: Equatable>(_ label: String, _ got: T, _ expected: T) {
        if got == expected { print("ok   \(label)") } else { failures += 1; print("FAIL \(label): expected \(expected), got \(got)") }
    }
    let fm = FileManager.default
    let root = fm.temporaryDirectory.appendingPathComponent("claude-keeper-selftest-\(UUID().uuidString)")
    defer { try? fm.removeItem(at: root) }
    func makeApp(_ name: String, id: String) throws -> String {
        let contents = root.appendingPathComponent(name + "/Contents")
        try fm.createDirectory(at: contents.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        let info = ["CFBundleIdentifier": id, "CFBundleExecutable": "launcher", "CFBundlePackageType": "APPL", launcherDataDirKey: "/data/old", launcherExecutableKey: "/bin/echo"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
        let script = contents.appendingPathComponent("MacOS/launcher")
        try Data("#!/bin/sh\nexec '/bin/echo' '--user-data-dir=/data/old' \"$@\"\n".utf8).write(to: script)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        try signLauncher(URL(fileURLWithPath: root.path + "/" + name))
        return root.path + "/" + name
    }
    do {
        let old = try makeApp("Claude (Old).app", id: launcherBundleIDPrefix + "old"), other = try makeApp("Other.app", id: "com.example.other")
        check("a 0.5.0 launcher is updated", try updateLauncher(at: old, keeper: "/k"), true)
        check("the updated launcher has the guard", fm.contents(atPath: old + "/Contents/MacOS/launcher"),
              Data(launcherScript(executable: "/bin/echo", dataDir: "/data/old", keeper: "/k").utf8))
        check("the updated launcher is executable", fm.isExecutableFile(atPath: old + "/Contents/MacOS/launcher"), true)
        check("a current launcher is left alone", try updateLauncher(at: old, keeper: "/k"), false)
        check("a launcher that names another Claude Keeper is updated", try updateLauncher(at: old, keeper: "/k2"), true)
        check("an app that is not a launcher is left alone", try updateLauncher(at: other, keeper: "/k"), false)
    } catch { failures += 1; print("FAIL launcher update: \(error)") }
    return failures
}
