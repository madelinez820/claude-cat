import Foundation

/// One open Claude Code session, as Claude Code itself records it in ~/.claude/sessions, or one Antigravity conversation.
public struct Session: Equatable {
    public enum Status: String { case busy, shell, idle, waiting }
    public enum App { case claude, antigravity }

    public let id: String
    public let pid: Int32
    public let name: String
    public internal(set) var status: Status
    /// What a claude:// link needs: "local_…" for sessions in the Claude desktop app, "session_…" for ones started through Remote Control.
    public let appSessionID: String?
    /// The last turn ended with a question for the user, though Claude Code itself reports the session as idle.
    public let asks: Bool
    /// The user has opened the session since that turn ended.
    public let opened: Bool
    /// The session the Claude app showed most recently.
    public let onScreen: Bool
    /// The SSH host it runs on, as the user typed it, or nil on this Mac. pid belongs to that computer.
    public let host: String?
    public let app: App
    /// Set when a session can also be reached through Remote Control.
    public let remoteControlID: String?
    /// It belongs to the Claude app on another computer, so the one on this Mac can't open it.
    public let missingHere: Bool
    /// Started by a script or another program ("claude -p"), so it has no window anywhere.
    public let inBackground: Bool
    /// The session that started this one, such as a thread that runs "claude -p" itself.
    public internal(set) var startedBy: String?

    public init(id: String, pid: Int32, name: String, status: Status, appSessionID: String? = nil, asks: Bool = false, opened: Bool = false, onScreen: Bool = false, host: String? = nil, app: App = .claude,
                remoteControlID: String? = nil, missingHere: Bool = false, inBackground: Bool = false) {
        self.id = id; self.pid = pid; self.name = name; self.status = status; self.appSessionID = appSessionID
        self.asks = asks; self.opened = opened; self.onScreen = onScreen; self.host = host; self.app = app
        self.remoteControlID = remoteControlID; self.missingHere = missingHere; self.inBackground = inBackground
    }

    public var needsYou: Bool { status == .waiting || (status != .busy && asks) }

    public var link: URL? { Self.link(appSessionID) }
    private static func link(_ id: String?) -> URL? {
        guard let id, isAppID(id) || isRemoteControlID(id) else { return nil }
        return URL(string: "claude://claude.ai/epitaxy/\(id)")
    }

    public enum Way: Equatable { case link(URL), process(Int32), sshWindow(String) }
    /// How to get to a Claude session from this Mac, best first. On an SSH host there may be no way at all.
    public var ways: [Way] {
        if let link, !missingHere { return [.link(link)] }
        guard let host else { return [.process(pid)] }
        // One in the Claude app over there isn't in any terminal, so a window connected to that computer wouldn't show it.
        let window: [Way] = appSessionID == nil && !inBackground ? [.sshWindow(host)] : []
        return window + [Self.link(remoteControlID)].compactMap { $0.map(Way.link) }
    }
    static func isAppID(_ id: String) -> Bool { id.range(of: "^local_[0-9a-f-]+$", options: .regularExpression) != nil }
    static func isRemoteControlID(_ id: String) -> Bool { id.range(of: "^session_[0-9A-Za-z_]+$", options: .regularExpression) != nil }
}

/// The Claude app's own record of each session. It knows what Claude Code doesn't: whether a finished turn
/// ended with a question, and when the user last looked. Nothing else is kept from the file.
final class AppRecords {
    struct Record { var asks = false, turnEnded = 0.0, focused = 0.0 }

    private let folder: URL
    private var cache: [String: (file: String, changed: Date, record: Record)] = [:]

    init(folder: URL) { self.folder = folder }

    func record(for id: String) -> Record? {
        let files = FileManager.default
        guard Session.isAppID(id), let file = cache[id]?.file ?? find(id + ".json") else { return nil }
        guard let changed = (try? files.attributesOfItem(atPath: file))?[.modificationDate] as? Date else { cache[id] = nil; return nil }
        if let known = cache[id], known.changed == changed { return known.record }
        guard let data = files.contents(atPath: file),
              let d = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return cache[id]?.record }
        let wrapUp = d["turnWrapUp"] as? [String: Any]
        let question = wrapUp?["needsUser"] as? String ?? ""
        let r = Record(asks: !question.isEmpty || wrapUp?["asksUser"] as? Bool == true,
                       turnEnded: d["lastTurnEdgeAt"] as? Double ?? 0, focused: d["lastFocusedAt"] as? Double ?? 0)
        cache[id] = (file, changed, r)
        return r
    }

    /// Records sit two folders down: account, then organization.
    private func find(_ name: String) -> String? {
        let files = FileManager.default
        for account in (try? files.contentsOfDirectory(atPath: folder.path)) ?? [] {
            let outer = folder.appendingPathComponent(account).path
            for org in (try? files.contentsOfDirectory(atPath: outer)) ?? [] {
                let path = "\(outer)/\(org)/\(name)"
                if files.fileExists(atPath: path) { return path }
            }
        }
        return nil
    }
}

/// Makes sessions out of the contents of status files, wherever they came from.
struct StatusFiles {
    /// parent: the number of the nearest process above it that has a status file too.
    struct File { let name: String, processStarted: Double, data: Data?; var parent: Int32? = nil }
    private enum Parsed { case session(Session, startedAt: Double), ignored, unknown }

    var host: String?
    private var lastGood: [String: Parsed] = [:]
    private var badSince: [String: Date] = [:]

    init(host: String? = nil) { self.host = host }

    /// files are those of running processes only. nil means they can't be understood.
    mutating func read(_ files: [File], now: Date) -> [Session]? {
        var sessions: [Session] = [], sawUnknown = false, parents: [String: Int32] = [:]
        for file in files {
            if let fresh = parse(file.data) { lastGood[file.name] = fresh; badSince[file.name] = nil }
            else {
                // Probably caught mid-write, so keep the last good copy for a moment.
                let since = badSince[file.name] ?? now
                badSince[file.name] = since
                if now.timeIntervalSince(since) > 10 { sawUnknown = true; continue }
            }
            switch lastGood[file.name] {
            case .session(let s, let startedAt)?:
                // A process much younger than the file has only inherited the number of a closed session.
                if file.processStarted <= startedAt + 60 { sessions.append(s); parents[s.id] = file.parent }
            case .unknown?: sawUnknown = true
            case .ignored?, nil: break
            }
        }
        let present = Set(files.map(\.name))
        lastGood = lastGood.filter { present.contains($0.key) }
        badSince = badSince.filter { present.contains($0.key) }
        let ids = Dictionary(sessions.map { ($0.pid, $0.id) }, uniquingKeysWith: { a, _ in a })
        for i in sessions.indices { sessions[i].startedBy = parents[sessions[i].id].flatMap { ids[$0] } }
        return sawUnknown ? nil : sessions
    }

    private func parse(_ data: Data?) -> Parsed? {
        guard let data, let d = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let pid = (d["pid"] as? Int).flatMap(Int32.init(exactly:)) else { return nil }
        let kind = d["kind"] as? String ?? ""
        if d["spare"] as? Bool == true || kind.hasPrefix("daemon") { return .ignored }
        guard let word = d["status"] as? String else { return .ignored } // still starting up
        guard let status = Session.Status(rawValue: word), let id = d["sessionId"] as? String,
              let startedAt = d["startedAt"] as? Double else { return .unknown }
        let folderName = (d["cwd"] as? String).map { ($0 as NSString).lastPathComponent }
        let name = [d["name"] as? String, folderName].compactMap { $0 }.first { !$0.isEmpty } ?? "Claude session"
        // Sessions started through Remote Control run in no window at all. One in a terminal can have a bridge ID too, but its terminal is the place to go.
        let bridgeID = d["bridgeSessionId"] as? String, windowless = d["entrypoint"] as? String == "sdk-cli"
        return .session(Session(id: id, pid: pid, name: name, status: status,
                                appSessionID: d["hostSessionId"] as? String ?? (windowless ? bridgeID : nil), host: host,
                                remoteControlID: bridgeID, inBackground: windowless && bridgeID == nil), startedAt: startedAt / 1000)
    }
}

/// Reads the status files. In this folder it only ever opens "<pid>.json"; the .key files beside them are private to Claude.
public final class SessionReader {
    private let folder: URL
    private let processStart: (Int32) -> Double?
    private let processParent: (Int32) -> Int32?
    private let appRecords: AppRecords?
    private var statusFiles = StatusFiles()

    /// processStart gives when a process started (seconds since 1970), or nil if it isn't running.
    public init(folder: URL, appFolder: URL? = nil, processParent: @escaping (Int32) -> Int32? = SessionReader.systemProcessParent, processStart: @escaping (Int32) -> Double? = SessionReader.systemProcessStart) {
        self.folder = folder; self.processStart = processStart; self.processParent = processParent; appRecords = appFolder.map(AppRecords.init)
    }

    /// nil means the files can't be understood, which must never look like "nothing is waiting".
    /// others: sessions on SSH hosts and in Antigravity, or nil if neither is in use. With them, this Mac needn't have run Claude Code itself.
    public func read(others: [Session]? = nil, now: Date = Date()) -> [Session]? {
        let names: [String]
        if let found = try? FileManager.default.contentsOfDirectory(atPath: folder.path) { names = found }
        else if others != nil, !FileManager.default.fileExists(atPath: folder.path) { names = [] }
        else { return nil }
        let pids = Set(names.filter { $0.hasSuffix(".json") }.compactMap { Int32($0.dropLast(5)) })
        let files = names.compactMap { file -> StatusFiles.File? in
            guard file.hasSuffix(".json"), let pid = Int32(file.dropLast(5)), let started = processStart(pid) else { return nil }
            return .init(name: file, processStarted: started, data: try? Data(contentsOf: folder.appendingPathComponent(file)),
                         parent: sequence(first: pid, next: processParent).dropFirst().prefix(40).first(where: pids.contains))
        }
        guard let local = statusFiles.read(files, now: now) else { return nil }
        var known = Set(local.map(\.id)) // one computer can be listed under two names
        return Self.foldHelpers(addAppRecords(to: local + (others ?? []).filter { known.insert($0.id).inserted }))
    }

    /// A session speaks for the helpers it started, which aren't listed. They have no window, and a script can start dozens.
    private static func foldHelpers(_ sessions: [Session]) -> [Session] {
        let byID = Dictionary(sessions.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        /// nil if nothing listed started it, or if that goes in circles, as when a script resumes the session it runs in.
        func top(_ s: Session) -> Session? {
            var above: [Session] = []
            while let next = (above.last ?? s).startedBy.flatMap({ byID[$0] }) {
                if next.id == s.id || above.contains(where: { $0.id == next.id }) { return nil }
                above.append(next)
            }
            return above.last
        }
        var waiting: Set<String> = [], working: Set<String> = [], helpers: Set<String> = []
        for s in sessions {
            guard let top = top(s) else { continue }
            helpers.insert(s.id)
            if s.status == .waiting { waiting.insert(top.id) } else if s.status == .busy { working.insert(top.id) }
        }
        return sessions.filter { !helpers.contains($0.id) }.map { s in
            var s = s
            // Its own question to the user comes before the work still going on.
            if waiting.contains(s.id) { s.status = .waiting } else if working.contains(s.id), !s.needsYou { s.status = .busy }
            return s
        }
    }

    private func addAppRecords(to sessions: [Session]) -> [Session] {
        guard let appRecords else { return sessions }
        let records = sessions.map { $0.appSessionID.flatMap(appRecords.record) }
        let latest = records.compactMap { $0?.focused }.max() ?? 0
        return zip(sessions, records).map { s, r in
            var full: Session
            if let r {
                full = Session(id: s.id, pid: s.pid, name: s.name, status: s.status, appSessionID: s.appSessionID,
                               asks: r.asks, opened: r.focused > r.turnEnded, onScreen: r.focused > 0 && r.focused == latest, host: s.host, app: s.app,
                               remoteControlID: s.remoteControlID)
            } else {
                guard s.host != nil, let id = s.appSessionID, Session.isAppID(id) else { return s }
                full = Session(id: s.id, pid: s.pid, name: s.name, status: s.status, appSessionID: id, host: s.host, app: s.app,
                               remoteControlID: s.remoteControlID, missingHere: true)
            }
            full.startedBy = s.startedBy
            return full
        }
    }

    public static func systemProcessStart(_ pid: Int32) -> Double? {
        guard let t = process(pid)?.kp_proc.p_un.__p_starttime else { return nil }
        return Double(t.tv_sec) + Double(t.tv_usec) / 1_000_000
    }
    /// nil at the top, or if it isn't running.
    public static func systemProcessParent(_ pid: Int32) -> Int32? {
        guard let parent = process(pid)?.kp_eproc.e_ppid, parent > 1 else { return nil }
        return parent
    }
    private static func process(_ pid: Int32) -> kinfo_proc? {
        var info = kinfo_proc(), size = MemoryLayout<kinfo_proc>.stride
        var mib = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info
    }
}
