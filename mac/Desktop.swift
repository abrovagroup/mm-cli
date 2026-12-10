import AppKit

/// AppleScript runs on the main thread. The Network.framework queue stays responsive
/// while iTerm or the system's Automation permission dialog is busy.
enum Desktop {
    private static let script = NSAppleScript(source: """
        on run argv
            set actionName to item 1 of argv
            set paneID to item 2 of argv
            set entries to {}
            set screenText to missing value
            with timeout of 5 seconds
                tell application id "com.googlecode.iterm2"
                    repeat with win in windows
                        repeat with paneTab in tabs of win
                            set paneIDs to get id of sessions of paneTab
                            repeat with pane in paneIDs
                                set ident to pane as text
                                set targetPane to session id ident of paneTab
                                if actionName is "input" then
                                    if ident is paneID then
                                        write targetPane text (item 3 of argv) newline no
                                        return true
                                    end if
                                else
                                    set end of entries to {ident, name of targetPane}
                                    if ident is paneID then set screenText to contents of targetPane
                                end if
                            end repeat
                        end repeat
                    end repeat
                end tell
            end timeout
            if actionName is "input" then error "Session closed"
            return {entries, screenText}
        end run
        """)

    /// Arguments are Apple event descriptors, including control keys, never script source.
    private static func run(_ arguments: [String]) throws -> NSAppleEventDescriptor {
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass),
                                          eventID: AEEventID(kAEOpenApplication),
                                          targetDescriptor: nil, returnID: AEReturnID(kAutoGenerateReturnID),
                                          transactionID: AETransactionID(kAnyTransactionID))
        let list = NSAppleEventDescriptor.list()
        for (index, value) in arguments.enumerated() {
            list.insert(NSAppleEventDescriptor(string: value), at: index + 1)
        }
        event.setParam(list, forKeyword: AEKeyword(keyDirectObject))
        var error: NSDictionary?
        guard let result = script?.executeAppleEvent(event, error: &error), error == nil else {
            throw NSError(domain: "MMCLI.iTerm", code: error?[NSAppleScript.errorNumber] as? Int ?? -1)
        }
        return result
    }

    private static var running: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: "com.googlecode.iterm2").isEmpty
    }

    static func snapshot(id: String?) throws -> [String: Any] {
        var entries = [[String: String]]()
        var reply: [String: Any] = ["type": "desktopSnapshot"]
        if running {
            let result = try run(["snapshot", id ?? ""])
            guard let list = result.atIndex(1), list.descriptorType == typeAEList else {
                throw NSError(domain: "MMCLI.iTerm", code: -1)
            }
            for index in 0..<list.numberOfItems {
                guard let row = list.atIndex(index + 1), let id = row.atIndex(1)?.stringValue,
                      let name = row.atIndex(2)?.stringValue else { continue }
                entries.append(["id": "iterm:" + id, "name": name])
            }
            if let screen = result.atIndex(2), screen.descriptorType == typeUnicodeText || screen.descriptorType == typeUTF8Text {
                reply["screen"] = screen.stringValue
            }
        }
        reply["sessions"] = entries
        return reply
    }

    static func write(_ text: String, to id: String) throws {
        guard running else { throw NSError(domain: "MMCLI.iTerm", code: -1) }
        _ = try run(["input", id, text])
    }
}
