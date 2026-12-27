import AppKit
import CartridgeKit
import UniformTypeIdentifiers

struct SavePage: Decodable {
    struct Row: Decodable {
        let label: String
        let detail: String
        let value: String
        let desktop: Bool?
        let danger: Bool?
        let game: String?
        let photo: String?
        let readOnly: Bool?
        let icon: String?
    }
    let title: String
    let detail: String
    let screen: String
    let rows: [Row]
    let focus: Int
    let depth: Int
}

/// Native picker, focus and input authority stay outside the shared model.
/// All reads and commits go through the same profile used to launch games.
@MainActor
final class SaveCenter {
    typealias Object = SaveVault.Object
    static let sections: [(id:String,icon:String,title:String,detail:String)] = [
        ("all","square.grid.2x2.fill","All Saves","Browse by game, last played or size."),
        ("import","square.and.arrow.down","Import Saves","Compare a file or backup before making changes."),
        ("export","square.and.arrow.up","Export Selected","Choose the files or scorebooks to share."),
        ("backup","externaldrive.badge.checkmark","Back Up All Saves","Check included files and exclusions."),
        ("history","clock.arrow.circlepath","Save History","Review, pin or restore past versions."),
        ("storage","internaldrive.fill","Storage Management","Installed games, saves, history and free space."),
        ("gallery","photo.on.rectangle.angled","Gallery","Check space, export or import screenshots."),
        ("removed","archivebox.fill","Saves for Uninstalled Games","Keep progress when a game leaves your library."),
    ]
    unowned let console: Console
    private(set) var caller: Panel?
    private var running = false
    private var serial = 0
    private var environment = Object()
    private var source: SaveBatch?
    private var output: SaveBatch?
    private var gallerySource: SaveBatch?
    private var galleryPlan: Object?
    private var photos = [String:Photo]()
    private var stamps = [String:String]()
    private var errorMessage: String?
    #if DEBUG
    var testURL: URL?
    var testDecision: Bool?
    private var scripted: Bool {
        console.testing && !console.interactive && CommandLine.arguments.contains("--saves")
            && CommandLine.arguments.contains("--smoke") && Bundle.main.bundleIdentifier == "com.someoneintexas.TeleOS.Checks"
    }
    #endif
    private var section = "all"
    private var id: String?

    init(console: Console) { self.console = console }

    func thumbnail(at index: Int) -> (photo: Photo, revision: String)? {
        guard let page = console.savePage, page.rows.indices.contains(index),
              let key = page.rows[index].photo, let photo = photos[key], let revision = stamps[key] else { return nil }
        return (photo, revision)
    }

    var choices: [Choice] {
        guard let page = console.savePage else {
            if let errorMessage {
                return [Choice("exclamationmark.triangle", "Save Data unavailable", detail:errorMessage) {
                    self.console.dismissPanel()
                }]
            }
            return [Choice("externaldrive", "Checking local storage…") {}]
        }
        return page.rows.enumerated().map { i, item in
            let icons = ["photos":"photo.on.rectangle", "history":"clock.arrow.circlepath",
                         "game":"gamecontroller", "info":"info.circle", "storage":"internaldrive"]
            let icon = item.danger == true ? "exclamationmark.triangle" :
                item.desktop == true ? "keyboard" : item.label == "Cancel" ? "arrow.uturn.backward" :
                icons[item.icon ?? ""] ?? "doc.text"
            let value = item.desktop == true ? "Mouse or keyboard" : item.value
            let select: (Bool) -> Void = { [weak self] desktop in
                self?.request(["action":"choose","screen":page.screen,"index":i], desktop:desktop)
            }
            return Choice(icon,item.label,detail:item.detail.isEmpty ? nil : item.detail,
                          value:value.isEmpty && item.readOnly != true ? nil : value,danger:item.danger == true,
                          id:item.game ?? "progress-\(i)",controllerAction:{ select(false) }) { select(true) }
        }
    }

    func open(_ section: String, id: String? = nil) {
        cancel()
        caller = console.panel
        self.section = section
        self.id = id
        console.present(.saveData)
        request(["action":"open","section":section,"id":id as Any], desktop:false)
    }

    func back() -> Bool {
        if !running, let page = console.savePage, page.depth > 1 {
            request(["action":"back"],desktop:false)
            console.audio.play(.back)
            return true
        }
        cancel()
        return false
    }

    func cancel() {
        serial += 1
        running = false
        console.savePage = nil
        errorMessage = nil
        environment = [:]
        source = nil
        output = nil
        gallerySource = nil
        galleryPlan = nil
        photos = [:]
        stamps = [:]
    }

    private func active(_ number: Int) -> Bool {
        guard case .saveData = console.panel else { return false }
        return serial == number && console.atHome && !console.poweringOff && !console.installing
    }

    private func request(_ input: Object, desktop: Bool) {
        guard !running else { return }
        let number = serial
        running = true
        console.hub.releaseInputs()
        Task { [weak self] in
            guard let self else { return }
            defer { if serial == number { running = false } }
            do {
                let vault = try console.saveProfile.open()
                if input["action"] as? String == "open" {
                    try await inventory(number)
                }
                guard active(number) else { return }
                var args = input
                args["env"] = environment
                var result = try dispatch(vault,args,desktop)
                while let effect = result["effect"] as? Object {
                    guard active(number), desktop, console.allowsDesktop else { throw SaveError("CANCELLED") }
                    result = try await perform(effect, vault, number)
                }
                if let id = result["cleanup"] as? String {
                    _ = try? vault.call(["op":"prune","id":id])
                    result = try dispatch(vault,["action":"refresh"],false)
                }
                guard active(number) else { return }
                try show(result)
            } catch {
                guard active(number) else { return }
                if let vault = try? console.saveProfile.open(), console.savePage != nil,
                   let result = try? dispatch(vault,["action":"cancel"],false), (try? show(result)) != nil {
                    if (error as? SaveError)?.code != "CANCELLED" {
                        console.toast = (error as? SaveError ?? SaveError()).localizedDescription
                    }
                } else {
                    console.savePage = nil
                    errorMessage = (error as? SaveError ?? SaveError()).localizedDescription
                }
            }
        }
    }

    private func dispatch(_ vault: SaveVault, _ args: Object, _ desktop: Bool) throws -> Object {
        var input = args
        input["op"] = "desk"
        input["desktop"] = desktop && console.allowsDesktop
        vault.member = { [weak self] i in
            guard let input = self?.source else { throw SaveError("STALE") }
            return try input.member(i)
        }
        vault.emit = { [weak self] i, text in
            guard let output = self?.output else { throw SaveError("STALE") }
            try output.append(i,Data(text.utf8))
        }
        defer { vault.member = nil; vault.emit = nil }
        return try vault.object(input)
    }

    private func show(_ result: Object) throws {
        let page = try JSONDecoder().decode(SavePage.self,from:JSONSerialization.data(withJSONObject:result))
        console.savePage = page
        if page.depth == 1 { source = nil }
        console.row = page.focus
        console.resetPointer()
        console.hub.releaseInputs()
    }

    nonisolated static func storage(_ folder: URL) -> Int? {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.fileSizeKey,.isRegularFileKey,.isDirectoryKey,.isSymbolicLinkKey]
        var bytes = 0, count = 0, invalid = false
        guard folder.path == folder.resolvingSymlinksInPath().path,
            let files = fm.enumerator(at: folder, includingPropertiesForKeys:Array(keys),errorHandler:{ _,_ in
                invalid = true
                return false
            }) else { return nil }
        for case let url as URL in files {
            count += 1
            guard count <= 200000, let info = try? url.resourceValues(forKeys:keys),
                  info.isSymbolicLink != true else { return nil }
            if [".git",".DS_Store"].contains(url.lastPathComponent) { files.skipDescendants(); continue }
            if info.isDirectory == true { continue }
            guard info.isRegularFile == true, let size = info.fileSize, size >= 0, bytes <= Int.max-size else { return nil }
            bytes += size
        }
        return invalid ? nil : bytes
    }

    private func inventory(_ number: Int) async throws {
        let installed = console.games
        let sizes = await Task.detached(priority:.userInitiated) {
            installed.map { Self.storage($0.manifest.deletingLastPathComponent()) }
        }.value
        guard active(number) else { throw SaveError("CANCELLED") }
        let library: [Object] = zip(installed,sizes).map { pair in
            let (g,n) = pair
            let bundled = g.manifest.deletingLastPathComponent().deletingLastPathComponent().path == Resources.cartridges.path
            let last = console.lastPlayed[g.id] ?? console.stats.records[g.id]?.last
            var item: Object = ["id":g.id, "title":g.title, "version":g.version as Any, "size":n as Any,
                                "origin":bundled ? "Bundled game" : "Installed game",
                                "lastPlayed":last?.timeIntervalSince1970 ?? 0,
                                "playedOn":last?.formatted(date:.abbreviated,time:.omitted) as Any,
                                "ambiguous":console.duplicateGameIDs.contains(g.id)]
            if let fresh = try? Cartridge(at:g.manifest), fresh.id == g.id {
                item["c"] = SaveProfile.contract(fresh)
            } else { item["unavailable"] = true }
            return item
        }
        // Ordinary save browsing never needs to scan a large photo library.
        guard section == "gallery" || section == "storage" else {
            environment = ["games":library]
            return
        }
        let gallery = console.gallery.store
        var info: Object = ["failed":true]
        do {
            let index = try await gallery.index()
            guard active(number) else { throw SaveError("CANCELLED") }
            var rows = [Object]()
            photos.removeAll()
            stamps.removeAll()
            if !index.photos.isEmpty {
                let folder = try SaveDirectory(gallery.folder)
                let formatter = DateFormatter()
                formatter.dateStyle = .medium
                formatter.timeStyle = .medium
                for photo in index.photos {
                    let key = photo.id.uuidString.lowercased()
                    let meta = photo.metadata
                    let stamp = try folder.stamp(photo.file.lastPathComponent)
                    guard let bytes = try photo.file.resourceValues(forKeys:[.fileSizeKey]).fileSize else {
                        throw SaveError("STALE")
                    }
                    photos[key] = photo
                    stamps[key] = stamp
                    formatter.timeZone = meta.zone
                    rows.append(["id":key, "title":meta.origin.label, "bytes":bytes,
                                 "gameID":meta.origin.gameID ?? "",
                                 "captured":Int((meta.capturedAt.timeIntervalSince1970*1000).rounded()),
                                 "saved":Int((meta.savedAt.timeIntervalSince1970*1000).rounded()),
                                 "date":formatter.string(from:meta.capturedAt),
                                 "detail":"\(meta.width) × \(meta.height) · \(meta.origin.screen) · \(meta.effect.rawValue)",
                                 "revision":stamp])
                }
            }
            info = ["items":rows,"skipped":index.skipped]
        } catch { if !active(number) { throw SaveError("CANCELLED") } }
        environment = ["games":library,"photos":info]
    }

    private func picker(folder: Bool, type: String = "json", number: Int) throws -> URL {
        #if DEBUG
        if scripted, let testURL, testURL.standardizedFileURL.path.hasPrefix(console.personal.path + "/") {
            return testURL
        }
        #endif
        guard active(number), console.allowsDesktop, console.interactive, NSApp.isActive else {
            throw SaveError("CANCELLED")
        }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = folder
        panel.canChooseFiles = !folder
        panel.canCreateDirectories = folder
        panel.resolvesAliases = false
        if !folder { panel.allowedContentTypes = [UTType(filenameExtension:type) ?? .data] }
        panel.prompt = folder ? "Export Here" : "Review"
        let base = FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0]
        let suggested = base.appendingPathComponent("TeleOS Saves",isDirectory:true)
        if FileManager.default.fileExists(atPath:suggested.path) { panel.directoryURL = suggested }
        else if folder { panel.directoryURL = base }
        panel.message = folder ? "Choose a folder for a new copy. No existing files will be replaced." :
            type == "json" ? "Open index.json inside the exported folder." : "Choose one .teleos-save package."
        guard panel.runModal() == .OK, let url = panel.url, active(number), console.allowsDesktop else {
            throw SaveError("CANCELLED")
        }
        return url
    }

    private func publish(_ batch: SaveBatch, to directory: URL, index: String?, number: Int) throws -> URL {
        do { return try batch.publish(to:directory, index:index) }
        catch let failure as SaveError where failure.code == "LOCAL_COPY" {
            guard active(number), console.allowsDesktop, console.interactive, NSApp.isActive else { throw failure }
            let prompt: Object = [
                "title":"Export to a local folder instead?",
                "reason":"This drive cannot publish a protected copy. Choose a local folder such as TeleOS Saves in Documents, then copy the completed export to the drive. Ignore any incomplete folder.",
                "accept":"Choose Folder"]
            guard GameSaveLink.alert(prompt) else { throw SaveError("CANCELLED") }
            let folder = try picker(folder:true, number:number)
            return try batch.publish(to:folder, index:index)
        }
    }

    private func perform(_ effect: Object, _ vault: SaveVault, _ number: Int) async throws -> Object {
        guard let type = effect["type"] as? String, let nonce = effect["nonce"] as? String else { throw SaveError() }
        func next(_ action: String, _ args: Object = [:]) throws -> Object {
            guard active(number), console.allowsDesktop else { throw SaveError("CANCELLED") }
            var input = args
            input["nonce"] = nonce
            input["action"] = action
            input["env"] = environment
            return try dispatch(vault,input,true)
        }
        func result(_ title: String, _ detail: String) throws -> Object {
            try next("result",["title":title,"detail":detail])
        }
        switch type {
        case "ask":
            let approved: Bool
            #if DEBUG
            if scripted { approved = testDecision == true }
            else { approved = console.interactive && NSApp.isActive && GameSaveLink.alert(effect) }
            #else
            approved = console.interactive && NSApp.isActive && GameSaveLink.alert(effect)
            #endif
            guard approved else { throw SaveError("CANCELLED") }
            try await inventory(number)
            try source?.verifySource()
            return try next("confirm")
        case "pick":
            let set = effect["set"] as? Bool == true
            let url = try picker(folder:false,type:set ? "json" : "teleos-save",number:number)
            let input = try SaveBatch()
            try input.load(url,kind:set ? .backup : .single)
            source = input
            try await inventory(number)
            return try next("picked",["indexText":input.indexText as Any,"count":input.count])
        case "destination":
            let dir = try picker(folder:true,number:number)
            let batch = try SaveBatch()
            output = batch
            defer { output = nil }
            try await inventory(number)
            guard let info = try next("publish")["effect"] as? Object,
                  info["type"] as? String == "publish", let key = info["nonce"] as? String,
                  let files = info["files"] as? Int, let exclusions = info["excluded"] as? Int,
                  batch.count == info["count"] as? Int else { throw SaveError() }
            let url = try publish(batch,to:dir,index:info["index"] as? String,number:number)
            let count = files == 1 ? "1 file" : "\(files) files"
            let detail = "\(count) · \(exclusions) excluded · \(url.deletingLastPathComponent().lastPathComponent) / \(url.lastPathComponent)"
            return try dispatch(vault,["action":"result","nonce":key,"detail":detail,
                                       "title":exclusions > 0 ? "Partial backup saved" : "Export saved"],true)
        case "galleryExport":
            guard let keys = effect["ids"] as? [String], !keys.isEmpty, Set(keys).count == keys.count else {
                throw SaveError("STALE")
            }
            let dir = try picker(folder:true,number:number)
            let batch = try SaveBatch(photos:true)
            let members = try localMembers(exporting:batch, keys:keys)
            guard let text = try vault.call(["op":"gallery","action":"pack","members":members]) as? String else {
                throw SaveError()
            }
            let url = try publish(batch,to:dir,index:text,number:number)
            let photos = members.count == 1 ? "1 screenshot" : "\(members.count) screenshots"
            return try result("Gallery exported","\(photos) · \(url.deletingLastPathComponent().lastPathComponent) / \(url.lastPathComponent)")
        case "galleryPick":
            let file = try picker(folder:false,number:number)
            let incoming = try SaveBatch(photos:true)
            try incoming.load(file,kind:.gallery)
            let plan = try await prepareGallery(incoming,vault,number)
            gallerySource = incoming
            galleryPlan = plan
            var fields = plan
            fields["count"] = (plan["include"] as? [Int])?.count ?? 0
            return try next("galleryPicked",fields)
        case "galleryCommit":
            guard let batch = gallerySource, let plan = galleryPlan else { throw SaveError("STALE") }
            defer { galleryPlan = nil; gallerySource = nil }
            let again = try await prepareGallery(batch,vault,number)
            guard let digest = plan["digest"] as? String, digest == again["digest"] as? String,
                  digest == effect["digest"] as? String, let include = plan["include"] as? [Int],
                  active(number), console.allowsDesktop, !console.gallery.writing else { throw SaveError("STALE") }
            let folder = console.gallery.store.folder
            try FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true)
            let destination = try SaveDirectory(folder)
            var count = 0
            do {
                for i in include {
                    try autoreleasepool {
                        try destination.publish("TeleOS-" + UUID().uuidString + ".png", bytes:batch.data(i))
                    }
                    count += 1
                }
            } catch {
                try await inventory(number)
                return try result("Partial gallery import","\(count) screens added. Verify your gallery and retry the original. Existing screenshots are protected.")
            }
            try await inventory(number)
            let photos = count == 1 ? "1 screenshot" : "\(count) screenshots"
            return try result("Gallery imported","\(photos) added. Existing photos stayed in place.")
        case "galleryDelete":
            guard let key = effect["id"] as? String, let photo = photos[key], let stamp = stamps[key],
                  !console.gallery.writing else { throw SaveError("STALE") }
            try SaveDirectory(console.gallery.store.folder).removePhoto(photo.file.lastPathComponent, expected:stamp)
            try await inventory(number)
            return try result("Screenshot deleted","Other screenshots are unchanged.")
        case "galleryDeleteGroup":
            guard let keys = effect["ids"] as? [String], let gameID = effect["gameID"] as? String,
                  !keys.isEmpty, keys.count == Set(keys).count, !console.gallery.writing,
                  Set(keys) == Set(photos.compactMap { key, photo in
                      (photo.metadata.origin.gameID ?? "") == gameID ? key : nil
                  }) else { throw SaveError("STALE") }
            let directory = try SaveDirectory(console.gallery.store.folder)
            // Check the whole group first and verify each file again at removal.
            let reviewed = try keys.map { key -> (String,String) in
                guard let name = photos[key]?.file.lastPathComponent, let stamp = stamps[key],
                      try directory.stamp(name) == stamp else { throw SaveError("STALE") }
                return (name,stamp)
            }
            var count = 0
            do {
                for (name,stamp) in reviewed {
                    if count > 0 { await Task.yield() }
                    guard active(number), console.allowsDesktop, !console.gallery.writing else {
                        throw SaveError("CANCELLED")
                    }
                    try directory.removePhoto(name, expected:stamp)
                    count += 1
                }
            } catch {
                try await inventory(number)
                return try result("Check your Gallery","Confirmed \(count) of \(keys.count) deletions. Check the remaining screenshots before retrying.")
            }
            try await inventory(number)
            let removed = count == 1 ? "1 screenshot" : "\(count) screenshots"
            return try result("Screenshots deleted","\(removed) removed. Other groups and saves are unchanged.")
        default: throw SaveError("INVALID")
        }
    }

    private func localMembers(exporting: SaveBatch? = nil, keys: [String]? = nil) throws -> [Object] {
        guard !console.gallery.writing else { throw SaveError("BUSY") }
        let selected = keys ?? Array(photos.keys)
        if selected.isEmpty { return [] }
        let dir = try SaveDirectory(console.gallery.store.folder)
        var rows = [Object]()
        for key in selected.sorted() {
            guard let name = photos[key]?.file.lastPathComponent,
                  try dir.stamp(name) == stamps[key] else { throw SaveError("STALE") }
            try autoreleasepool {
                let data = try dir.read(name,limit:220000000)
                try exporting?.append(rows.count,data)
                rows.append(["id":key,"bytes":data.count,"sha256":SaveVault.digest(data)])
            }
        }
        return rows
    }

    private func prepareGallery(_ batch: SaveBatch, _ vault: SaveVault, _ number: Int) async throws -> Object {
        try batch.verifySource()
        guard let text = batch.indexText else { throw SaveError("INVALID") }
        let index = try vault.object(["op":"gallery","action":"open","text":text])
        guard let expected = index["members"] as? [Object], expected.count == batch.count else {
            throw SaveError("INVALID")
        }
        let store = PhotoStore(folder:batch.stage.root)
        let input = try await store.index()
        guard input.skipped == 0, input.photos.count == batch.count else { throw SaveError("INVALID") }
        var members = [Object]()
        for (i,photo) in input.photos.enumerated() {
            _ = try await store.preview(photo,maxSize:64)
            try autoreleasepool {
                let data = try batch.data(i)
                members.append(["id":photo.id.uuidString.lowercased(),"bytes":data.count,"sha256":SaveVault.digest(data)])
            }
        }
        try await inventory(number)
        let local = try localMembers()
        guard (environment["photos"] as? Object)?["failed"] as? Bool != true else { throw SaveError() }
        return try vault.object(["op":"gallery","action":"plan","text":text,"members":members,"local":local])
    }
}
