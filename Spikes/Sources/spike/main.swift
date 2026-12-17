import AppKit
import SpikeKit
import CoreServices

func fail(_ s: String) -> Never { FileHandle.standardError.write(Data((s + "\n").utf8)); exit(2) }
let args = CommandLine.arguments
guard args.count >= 3 else { fail("usage: spike <roundtrip|edits|conflict|watch|coordwrite|observe [seconds]> <vault-or-file>") }
let target = URL(fileURLWithPath: args[2])
// These commands write (coordwrite, conflict, watch). Only `observe` is read-only, and it is the only one allowed on a live iCloud vault.
if args[1] != "observe" && args[1] != "roundtrip" { guard !target.path.contains("Mobile Documents") else { fail("refusing to run a writing spike inside an iCloud container; use a copy") } }
guard !target.path.contains("'") else { fail("path must not contain a single quote (it is interpolated into shell commands)") }
_ = NSApplication.shared

func ms(_ t: DispatchTime) -> Double { Double(DispatchTime.now().uptimeNanoseconds - t.uptimeNanoseconds) / 1e6 }

// MARK: 0B-1 round trip: bytes -> editor buffer -> bytes, no edits
func roundtrip() {
    let files = Vault.markdownFiles(in: target)
    var invalidUTF8: [String] = [], storageDiff: [String] = [], viewDiff: [String] = [], styledDiff: [String] = []
    var crlf = 0, bom = 0, noFinalNL = 0, nul = 0
    let tv = NSTextView(usingTextLayoutManager: true)
    tv.isRichText = false
    var biggest: (Int, URL)? = nil
    let t0 = DispatchTime.now()
    for url in files {
        guard let data = try? Data(contentsOf: url) else { continue }
        if data.contains(0x0D) { crlf += 1 }
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { bom += 1 }
        if data.contains(0) { nul += 1 }
        if let l = data.last, l != 0x0A { noFinalNL += 1 }
        if biggest == nil || data.count > biggest!.0 { biggest = (data.count, url) }
        guard let text = String(data: data, encoding: .utf8) else { invalidUTF8.append(url.path); continue }
        let st = NSTextStorage(string: text)
        if Data(st.string.utf8) != data { storageDiff.append(url.lastPathComponent) }
        tv.string = text
        if Data(tv.string.utf8) != data { viewDiff.append(url.lastPathComponent) }
        SourceStyler.apply(to: st)
        if Data(st.string.utf8) != data { styledDiff.append(url.lastPathComponent) }
    }
    print("files: \(files.count)  (\(String(format: "%.0f", ms(t0))) ms for read+3 round trips+styling)")
    print("invalid UTF-8: \(invalidUTF8.count) \(invalidUTF8.prefix(3))")
    print("contain CR: \(crlf)  BOM: \(bom)  NUL: \(nul)  no final newline: \(noFinalNL)")
    print("NSTextStorage round-trip mismatches: \(storageDiff.count) \(storageDiff.prefix(3))")
    print("NSTextView (TextKit 2: \(tv.textLayoutManager != nil)) round-trip mismatches: \(viewDiff.count) \(viewDiff.prefix(3))")
    print("after styling attributes, mismatches: \(styledDiff.count) \(styledDiff.prefix(3))")
    if let (size, url) = biggest, let text = try? String(contentsOf: url, encoding: .utf8) {
        // cost on the largest note
        let st = NSTextStorage(string: text)
        var t = DispatchTime.now(); SourceStyler.apply(to: st); let styleMs = ms(t)
        let v = NSTextView(usingTextLayoutManager: true)
        v.frame = NSRect(x: 0, y: 0, width: 720, height: 800)
        t = DispatchTime.now(); v.string = text; let setMs = ms(t)
        t = DispatchTime.now()
        if let tlm = v.textLayoutManager { tlm.ensureLayout(for: tlm.documentRange) }
        let layoutMs = ms(t)
        print("largest note: \(url.lastPathComponent) \(size/1024) KB, \(text.utf16.count) UTF-16 units; style \(String(format: "%.0f", styleMs)) ms, setString \(String(format: "%.0f", setMs)) ms, full TK2 layout \(String(format: "%.0f", layoutMs)) ms")
    }
}

// MARK: 0B-2 targeted edits through a real NSTextView; the saved bytes must equal original spliced at the edit
func edits() {
    let files = Vault.markdownFiles(in: target)
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 800), styleMask: [.titled], backing: .buffered, defer: false)
    let tv = NSTextView(usingTextLayoutManager: true)
    tv.isRichText = false; tv.allowsUndo = true
    // the settings an editor of Markdown source must switch off or it silently rewrites text
    tv.isAutomaticQuoteSubstitutionEnabled = false; tv.isAutomaticDashSubstitutionEnabled = false
    tv.isAutomaticTextReplacementEnabled = false; tv.isAutomaticSpellingCorrectionEnabled = false
    tv.isAutomaticLinkDetectionEnabled = false; tv.isAutomaticDataDetectionEnabled = false
    tv.smartInsertDeleteEnabled = false
    window.contentView = tv
    var ok = 0, bad: [String] = [], undoOK = 0, undoBad: [String] = [], total = 0
    var spans: [(Int, Int)] = []
    for (i, url) in files.enumerated() where i % 7 == 0 {
        guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8), !text.isEmpty else { continue }
        total += 1
        tv.string = text
        SourceStyler.apply(to: tv.textStorage!)
        let ns = text as NSString
        // edit: insert in the middle (at a UTF-16 boundary that is not inside a surrogate pair), replace nothing
        var loc = ns.length / 2
        if loc > 0, loc < ns.length, UTF16.isTrailSurrogate(ns.character(at: loc)) { loc -= 1 }
        let insert = "EDIT"
        tv.insertText(insert, replacementRange: NSRange(location: loc, length: 0))
        let saved = Data(tv.string.utf8)
        // expected = original bytes spliced at the byte offset of `loc`
        let byteOff = String(ns.substring(to: loc)).utf8.count
        var expected = data.prefix(byteOff); expected.append(contentsOf: insert.utf8); expected.append(data.suffix(from: byteOff))
        let d = ByteDiff(data, saved)
        spans.append((d.oldMiddle, d.newMiddle))
        if saved == expected && d.oldMiddle == 0 && d.newMiddle == insert.utf8.count { ok += 1 } else { bad.append(url.lastPathComponent) }
        // undo must restore the exact original bytes
        if let um = tv.undoManager {
            um.undo()
            if Data(tv.string.utf8) == data { undoOK += 1 } else { undoBad.append(url.lastPathComponent) }
        }
    }
    print("targeted-edit files tested: \(total)  exact-splice OK: \(ok)  mismatches: \(bad.count) \(bad.prefix(3))")
    print("undo restores original bytes: \(undoOK) ok, \(undoBad.count) bad \(undoBad.prefix(3))  (undoManager available: \(tv.undoManager != nil))")
    print("changed span (old,new bytes) is always (0,4): \(spans.allSatisfy { $0 == (0, 4) })")
}

// MARK: 0C-1 conflict + save-strategy behaviour on scratch copies
func conflict() {
    let fm = FileManager.default
    let dir = target.appendingPathComponent("_spike-scratch/conflict", isDirectory: true)
    try? fm.removeItem(at: dir); try! fm.createDirectory(at: dir, withIntermediateDirectories: true)
    func scratch(_ name: String, _ s: String) -> URL { let u = dir.appendingPathComponent(name); try! Data(s.utf8).write(to: u); return u }
    func check(_ name: String, _ cond: Bool, _ detail: String = "") { print((cond ? "PASS " : "FAIL ") + name + (detail.isEmpty ? "" : "  [\(detail)]")) }
    func attempt(_ f: () throws -> Void) -> Error? { do { try f(); return nil } catch { return error } }
    func isConflict(_ e: Error?) -> Bool { if case .conflict? = (e as? SaveError) { return true }; return false }

    // 1 clean save
    var u = scratch("a.md", "hello\n"); var snap = try! NoteIO.load(u)
    check("clean save succeeds", attempt { _ = try NoteIO.save(Data("hello world\n".utf8), to: u, base: snap) } == nil)
    // 2 external edit after load -> blocked, external content intact
    u = scratch("b.md", "hello\n"); snap = try! NoteIO.load(u)
    try! Data("hello from obsidian\n".utf8).write(to: u)
    let e = attempt { _ = try NoteIO.save(Data("mine\n".utf8), to: u, base: snap) }
    check("external edit blocks save", isConflict(e))
    check("external content survives", (try? String(contentsOf: u, encoding: .utf8)) == "hello from obsidian\n")
    // 3 touch only (mtime changes, bytes same) -> not a conflict
    u = scratch("c.md", "hello\n"); snap = try! NoteIO.load(u)
    Thread.sleep(forTimeInterval: 1.1); try! fm.setAttributes([.modificationDate: Date()], ofItemAtPath: u.path)
    check("mtime-only change is not a conflict", attempt { _ = try NoteIO.save(Data("mine\n".utf8), to: u, base: snap) } == nil)
    // 4 external rewrote the same bytes someone else is saving -> allowed
    u = scratch("d.md", "hello\n"); snap = try! NoteIO.load(u)
    try! Data("same\n".utf8).write(to: u)
    check("external edit identical to ours is allowed", attempt { _ = try NoteIO.save(Data("same\n".utf8), to: u, base: snap) } == nil)
    // 5 deleted
    u = scratch("e.md", "x\n"); snap = try! NoteIO.load(u); try! fm.removeItem(at: u)
    check("deleted file reported as missing, not recreated", { if case .missing? = (attempt { _ = try NoteIO.save(Data("y".utf8), to: u, base: snap) } as? SaveError) { return true }; return false }() && !fm.fileExists(atPath: u.path))
    // 6 strategies: what do they preserve? (inode, xattr, permissions, hard link)
    for strat: NoteIO.Strategy in [.replaceItem, .dataAtomic, .inPlace] {
        let name = "s-\(strat).md"; u = scratch(name, "line\n")
        try! fm.setAttributes([.posixPermissions: 0o640], ofItemAtPath: u.path)
        setxattr(u.path, "com.example.keep", "v", 1, 0, 0)
        let inodeBefore = (try! fm.attributesOfItem(atPath: u.path)[.systemFileNumber] as! NSNumber).intValue
        snap = try! NoteIO.load(u)
        _ = try! NoteIO.save(Data("line\nmore\n".utf8), to: u, base: snap, strategy: strat)
        let a = try! fm.attributesOfItem(atPath: u.path)
        let inodeAfter = (a[.systemFileNumber] as! NSNumber).intValue
        let perm = (a[.posixPermissions] as! NSNumber).intValue
        let xa = getxattr(u.path, "com.example.keep", nil, 0, 0, 0) > 0
        let tmpLeft = (try? fm.contentsOfDirectory(atPath: dir.path).filter { $0.contains("tmp") || $0.hasPrefix(".") }) ?? []
        print("INFO strategy \(strat): same inode=\(inodeBefore == inodeAfter) perms 640 kept=\(perm == 0o640) xattr kept=\(xa) stray temp files=\(tmpLeft.count)")
    }
    try? fm.removeItem(at: dir.deletingLastPathComponent())
}

// MARK: 0C-2 which change-detection mechanism sees which kind of external write, and how fast
final class Presenter: NSObject, NSFilePresenter {
    let url: URL; let log: (String) -> Void
    let presentedItemOperationQueue = OperationQueue()
    var presentedItemURL: URL? { url }
    init(_ u: URL, _ l: @escaping (String) -> Void) { url = u; log = l; super.init() }
    func presentedItemDidChange() { log("presenter.didChange") }
    func presentedItemDidMove(to newURL: URL) { log("presenter.didMove") }
    func accommodatePresentedItemDeletion(completionHandler: @escaping (Error?) -> Void) { log("presenter.deleted"); completionHandler(nil) }
}

func watch() {
    let fm = FileManager.default
    let dir = target.appendingPathComponent("_spike-scratch/watch", isDirectory: true)
    try? fm.removeItem(at: dir); try! fm.createDirectory(at: dir, withIntermediateDirectories: true)
    let file = dir.appendingPathComponent("note.md"); try! Data("start\n".utf8).write(to: file)
    let lock = NSLock(); var events: [String] = []
    var t0 = DispatchTime.now()   // guarded by `lock`
    func rec(_ s: String) { lock.lock(); events.append(String(format: "%@ +%.0fms", s, ms(t0))); lock.unlock() }

    let presenter = Presenter(file, rec); NSFileCoordinator.addFilePresenter(presenter)
    // FSEvents on the directory (the vault-wide mechanism)
    var ctx = FSEventStreamContext(version: 0, info: nil, retain: nil, release: nil, copyDescription: nil)
    let cb: FSEventStreamCallback = { _, _, n, paths, flags, _ in
        let p = unsafeBitCast(paths, to: NSArray.self) as! [String]
        for i in 0..<n { logFS(p[i], flags[i]) }
    }
    let stream = FSEventStreamCreate(nil, cb, &ctx, [dir.path] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.05,
                                     FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagUseCFTypes))!
    fsLog = rec
    FSEventStreamSetDispatchQueue(stream, DispatchQueue.main); FSEventStreamStart(stream)
    // kqueue/DispatchSource on the file descriptor
    var fd = open(file.path, O_EVTONLY)
    var src: DispatchSourceFileSystemObject? = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .extend, .delete, .rename, .attrib], queue: .main)
    src!.setEventHandler { rec("kqueue.\(src!.data)") }; src!.resume()

    func sh(_ cmd: String) { let p = Process(); p.executableURL = URL(fileURLWithPath: "/bin/sh"); p.arguments = ["-c", cmd]; try! p.run(); p.waitUntilExit() }
    let f = file.path, py = "/usr/bin/python3"
    let scenarios: [(String, String)] = [
        ("in-place append (sh >>)", "printf 'x\\n' >> '\(f)'"),
        ("truncate+write (sh >)", "printf 'y\\n' > '\(f)'"),
        ("atomic replace (python tmp+os.replace)", "\(py) -I -c \"import os,sys;p=sys.argv[1];open(p+'.t','w').write('z\\n');os.replace(p+'.t',p)\" '\(f)'"),
        ("mtime-only (touch)", "touch '\(f)'"),
        ("coordinated write from other process", "'\(CommandLine.arguments[0])' coordwrite '\(f)'"),
    ]
    DispatchQueue.global().async {
        for (name, cmd) in scenarios {
            lock.lock(); events.removeAll(); t0 = DispatchTime.now(); lock.unlock()
            sh(cmd); Thread.sleep(forTimeInterval: 1.5)
            lock.lock(); let ev = events; lock.unlock()
            print("\(name):"); print(ev.isEmpty ? "  (no events from any mechanism)" : ev.map { "  " + $0 }.joined(separator: "\n"))
            // kqueue loses the file after rename/replace: re-arm like a real implementation must
            DispatchQueue.main.sync {
                src?.cancel(); close(fd); fd = open(file.path, O_EVTONLY)
                src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .extend, .delete, .rename, .attrib], queue: .main)
                src!.setEventHandler { rec("kqueue.\(src!.data)") }; src!.resume()
            }
        }
        DispatchQueue.main.async { try? fm.removeItem(at: dir.deletingLastPathComponent()); exit(0) }
    }
    dispatchMain()
}
nonisolated(unsafe) var fsLog: ((String) -> Void)?
func logFS(_ path: String, _ flags: FSEventStreamEventFlags) {
    var f: [String] = []
    if flags & FSEventStreamEventFlags(kFSEventStreamEventFlagItemModified) != 0 { f.append("modified") }
    if flags & FSEventStreamEventFlags(kFSEventStreamEventFlagItemCreated) != 0 { f.append("created") }
    if flags & FSEventStreamEventFlags(kFSEventStreamEventFlagItemRenamed) != 0 { f.append("renamed") }
    if flags & FSEventStreamEventFlags(kFSEventStreamEventFlagItemRemoved) != 0 { f.append("removed") }
    if flags & FSEventStreamEventFlags(kFSEventStreamEventFlagItemInodeMetaMod) != 0 { f.append("inodeMeta") }
    fsLog?("fsevents[\((path as NSString).lastPathComponent):\(f.joined(separator: ","))]")
}

// MARK: 0A passive observation of who writes where (FSEvents is read-only; nothing here opens files for writing)
nonisolated(unsafe) var seen: [String: Int] = [:]
func observe() {
    let secs = Double(args.count > 3 ? args[3] : "60") ?? 60
    let root = target.path
    var ctx = FSEventStreamContext(version: 0, info: nil, retain: nil, release: nil, copyDescription: nil)
    let cb: FSEventStreamCallback = { _, _, n, paths, flags, _ in
        let p = unsafeBitCast(paths, to: NSArray.self) as! [String]
        for i in 0..<n {
            let fl = flags[i]
            guard fl & FSEventStreamEventFlags(kFSEventStreamEventFlagItemIsFile) != 0 else { continue }
            var tag = ""
            if fl & FSEventStreamEventFlags(kFSEventStreamEventFlagItemModified) != 0 { tag += "M" }
            if fl & FSEventStreamEventFlags(kFSEventStreamEventFlagItemCreated) != 0 { tag += "C" }
            if fl & FSEventStreamEventFlags(kFSEventStreamEventFlagItemRenamed) != 0 { tag += "R" }
            if fl & FSEventStreamEventFlags(kFSEventStreamEventFlagItemRemoved) != 0 { tag += "D" }
            seen["\(tag)\t\(p[i])", default: 0] += 1
        }
    }
    let st = FSEventStreamCreate(nil, cb, &ctx, [root] as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.2,
                                 FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes))!
    FSEventStreamSetDispatchQueue(st, .main); FSEventStreamStart(st)
    DispatchQueue.main.asyncAfter(deadline: .now() + secs) {
        FSEventStreamStop(st)
        // paths only, relative to the vault; never contents
        for (k, v) in seen.sorted(by: { $0.key < $1.key }) {
            let parts = k.split(separator: "\t", maxSplits: 1).map(String.init)
            print("\(v)x [\(parts[0])] \(parts.count > 1 ? parts[1].replacingOccurrences(of: root, with: "") : "")")
        }
        if seen.isEmpty { print("(no file events in \(Int(secs))s)") }
        exit(0)
    }
    dispatchMain()
}

func coordwrite() {
    let snap = try! NoteIO.load(target)
    _ = try! NoteIO.save(Data("coordinated\n".utf8), to: target, base: snap)
}

switch args[1] {
case "roundtrip": roundtrip()
case "edits": edits()
case "conflict": conflict()
case "watch": watch()
case "coordwrite": coordwrite()
case "observe": observe()
default: fail("unknown command")
}
