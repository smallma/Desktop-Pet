import AppKit

enum SkinPackages {
    struct Manifest: Codable {
        let formatVersion: Int
        let id: String
        let name: String
        let actions: [String: String]
        let poses: [String: String]
        let legacyCues: Bool

        init(id: String, name: String, actions: [String: String] = [:], poses: [String: String] = [:], legacyCues: Bool = false) {
            formatVersion = 1
            self.id = id; self.name = name; self.actions = actions; self.poses = poses; self.legacyCues = legacyCues
        }
        private enum CodingKeys: String, CodingKey { case formatVersion, id, name, actions, poses, legacyCues }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            formatVersion = try c.decode(Int.self, forKey: .formatVersion)
            id = try c.decode(String.self, forKey: .id)
            name = try c.decode(String.self, forKey: .name)
            actions = try c.decodeIfPresent([String: String].self, forKey: .actions) ?? [:]
            poses = try c.decodeIfPresent([String: String].self, forKey: .poses) ?? [:]
            legacyCues = try c.decodeIfPresent(Bool.self, forKey: .legacyCues) ?? false
        }
    }

    enum PackageError: LocalizedError {
        case invalid(String)
        var errorDescription: String? {
            switch self { case .invalid(let message): return message }
        }
    }

    static var installedRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DesktopPetShare/Skins", isDirectory: true)
    }
    static func validID(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 64 && id.utf8.allSatisfy {
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 95 || $0 == 45
        }
    }
    static func bundledDirectory(_ id: String, bundle: Bundle = .main) -> URL? {
        guard validID(id), let root = bundle.resourceURL?.appendingPathComponent("Skins", isDirectory: true) else { return nil }
        let folder = root.appendingPathComponent(id, isDirectory: true)
        return FileManager.default.fileExists(atPath: folder.appendingPathComponent("pet-atlas.json").path) ? folder : nil
    }
    static func directory(_ id: String, bundle: Bundle = .main, installedRoot: URL? = nil) -> URL? {
        if let builtIn = bundledDirectory(id, bundle: bundle) { return builtIn }
        guard validID(id) else { return nil }
        let folder = (installedRoot ?? self.installedRoot).appendingPathComponent(id, isDirectory: true)
        guard let pack = manifest(in: folder), pack.formatVersion == 1, pack.id == id,
              FileManager.default.fileExists(atPath: folder.appendingPathComponent("pet-atlas.png").path),
              FileManager.default.fileExists(atPath: folder.appendingPathComponent("pet-atlas.json").path) else { return nil }
        return folder
    }
    static func resourceURL(_ id: String, relativePath: String, bundle: Bundle = .main, installedRoot: URL? = nil) -> URL? {
        guard !relativePath.contains(".."), !relativePath.hasPrefix("/") else { return nil }
        return directory(id, bundle: bundle, installedRoot: installedRoot)?.appendingPathComponent(relativePath)
    }
    static func availableIDs(bundle: Bundle = .main, installedRoot: URL? = nil) -> [String] {
        let fm = FileManager.default
        let bundled = bundledIDs(bundle: bundle)
        let installed = (try? fm.contentsOfDirectory(atPath: (installedRoot ?? self.installedRoot).path)) ?? []
        return Array(Set(bundled + installed)).filter { directory($0, bundle: bundle, installedRoot: installedRoot) != nil }.sorted()
    }
    static func bundledIDs(bundle: Bundle = .main) -> [String] {
        let root = bundle.resourceURL?.appendingPathComponent("Skins")
        let names = root.flatMap {
            try? FileManager.default.contentsOfDirectory(atPath: $0.path)
        } ?? []
        return names.filter { bundledDirectory($0, bundle: bundle) != nil }.sorted()
    }
    static func manifest(in directory: URL) -> Manifest? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("manifest.json")) else { return nil }
        return try? JSONDecoder().decode(Manifest.self, from: data)
    }

    private static func ditto(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = arguments
        let errors = Pipe(); process.standardError = errors
        try process.run(); process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw PackageError.invalid("造型壓縮檔無法讀寫。") }
    }
    private static func temporaryDirectory() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("desktop-pet-skin-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
    private static func validateTree(_ folder: URL) throws {
        let fm = FileManager.default
        let rootPath = folder.resolvingSymlinksInPath().path
        guard let entries = fm.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]) else {
            throw PackageError.invalid("讀不到造型檔案。")
        }
        var total: Int64 = 0, count = 0
        for case let item as URL in entries {
            let values = try item.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard values.isSymbolicLink != true else { throw PackageError.invalid("造型不能包含捷徑或連結。") }
            let filePath = item.resolvingSymlinksInPath().path
            guard filePath.hasPrefix(rootPath + "/") else { throw PackageError.invalid("造型檔案超出資料夾範圍。") }
            let relative = String(filePath.dropFirst(rootPath.count + 1))
            if values.isRegularFile != true {
                guard relative == "props" else { throw PackageError.invalid("造型包含不支援的資料夾：\(relative)") }
                continue
            }
            let allowed = ["manifest.json", "pet-atlas.json", "pet-atlas.png", "thumbnail.png"].contains(relative)
                || (relative.hasPrefix("props/") && relative.hasSuffix(".png") && !relative.dropFirst(6).contains("/"))
            guard allowed else { throw PackageError.invalid("造型包含不支援的檔案：\(relative)") }
            count += 1; total += Int64(values.fileSize ?? 0)
            guard count <= 24, total <= 96 * 1024 * 1024 else { throw PackageError.invalid("造型包太大。") }
        }
    }
    private static func unzip(_ arguments: [String], limit: Int) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = arguments
        let output = Pipe(); process.standardOutput = output; process.standardError = FileHandle.nullDevice
        try process.run()
        var data = Data()
        while let chunk = try output.fileHandleForReading.read(upToCount: 64 * 1024), !chunk.isEmpty {
            data.append(chunk)
            if data.count > limit {
                process.terminate(); process.waitUntilExit()
                throw PackageError.invalid("造型包太大。")
            }
        }
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw PackageError.invalid("造型 ZIP 無法讀取。") }
        return data
    }
    static func export(_ id: String, to archive: URL, bundle: Bundle = .main, installedRoot: URL? = nil) throws {
        guard let source = directory(id, bundle: bundle, installedRoot: installedRoot),
              let atlas = PetAtlas(skin: id, bundle: bundle, installedRoot: installedRoot) else {
            throw PackageError.invalid("找不到可匯出的造型。")
        }
        guard NSImage(contentsOf: source.appendingPathComponent("thumbnail.png")) != nil else {
            throw PackageError.invalid("造型缺少可用的縮圖。")
        }
        if atlas.clips.values.contains(where: { $0.fx.contains(where: { $0.fx == "volt" }) }) &&
            NSImage(contentsOf: source.appendingPathComponent("props/pod.png")) == nil {
            throw PackageError.invalid("這套角色的 Volt 特效缺少 pod.png 配件。")
        }
        let fm = FileManager.default, temp = try temporaryDirectory()
        defer { try? fm.removeItem(at: temp) }
        let staged = temp.appendingPathComponent(id, isDirectory: true)
        try fm.createDirectory(at: staged, withIntermediateDirectories: true)
        for file in ["pet-atlas.json", "pet-atlas.png", "thumbnail.png"] {
            let from = source.appendingPathComponent(file)
            if fm.fileExists(atPath: from.path) { try fm.copyItem(at: from, to: staged.appendingPathComponent(file)) }
        }
        let props = source.appendingPathComponent("props", isDirectory: true)
        if fm.fileExists(atPath: props.path) { try fm.copyItem(at: props, to: staged.appendingPathComponent("props", isDirectory: true)) }
        let original = manifest(in: source)
        let pack = original ?? Manifest(id: id, name: atlas.name, legacyCues: true)
        try JSONEncoder().encode(pack).write(to: staged.appendingPathComponent("manifest.json"))
        try validateTree(staged)
        try ditto(["-c", "-k", "--norsrc", "--keepParent", staged.path, archive.path])
    }
    @discardableResult
    static func install(from archive: URL, bundle: Bundle = .main, installedRoot: URL? = nil) throws -> String {
        let fm = FileManager.default
        guard archive.pathExtension.lowercased() == "zip",
              let size = try? archive.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 64 * 1024 * 1024 else {
            throw PackageError.invalid("請選擇小於 64 MB 的造型 ZIP。")
        }
        let temp = try temporaryDirectory()
        defer { try? fm.removeItem(at: temp) }
        let list = try unzip(["-Z", "-1", archive.path], limit: 16 * 1024)
        guard let listing = String(data: list, encoding: .utf8) else { throw PackageError.invalid("造型檔名無法辨識。") }
        let names = listing.split(separator: "\n").map(String.init)
        let files = names.filter { !$0.hasSuffix("/") }
        let rootNames = Set(names.compactMap { $0.split(separator: "/").first.map(String.init) })
        guard rootNames.count == 1, let id = rootNames.first, validID(id),
              files.count >= 3, files.count <= 24, Set(files).count == files.count else {
            throw PackageError.invalid("造型 ZIP 的檔案結構不正確。")
        }
        let folder = temp.appendingPathComponent(id, isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var total = 0
        for name in names {
            let components = name.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            let relative = String(name.dropFirst(id.count + 1))
            let base = ["manifest.json", "pet-atlas.json", "pet-atlas.png", "thumbnail.png"].contains(relative)
            let prop = components.count == 3 && components[1] == "props" &&
                components[2].hasSuffix(".png") && validID(String(components[2].dropLast(4)))
            let allowedDirectory = name == id + "/" || name == id + "/props/"
            guard name.hasPrefix(id + "/"), base || prop || allowedDirectory else {
                throw PackageError.invalid("造型 ZIP 含有不支援的檔案路徑。")
            }
            if name.hasSuffix("/") { continue }
            let individualLimit: Int
            switch relative {
            case "manifest.json": individualLimit = 16 * 1024
            case "pet-atlas.json": individualLimit = 4 * 1024 * 1024
            case "thumbnail.png": individualLimit = 2 * 1024 * 1024
            case "pet-atlas.png": individualLimit = 64 * 1024 * 1024
            default: individualLimit = 4 * 1024 * 1024
            }
            let bytes = try unzip(["-p", archive.path, name], limit: min(individualLimit, 96 * 1024 * 1024 - total))
            total += bytes.count
            guard total <= 96 * 1024 * 1024 else { throw PackageError.invalid("造型包太大。") }
            let target = folder.appendingPathComponent(relative)
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: target)
        }
        guard let pack = manifest(in: folder), pack.formatVersion == 1, validID(pack.id),
              pack.id == id, !pack.name.isEmpty, pack.name.count <= 80 else {
            throw PackageError.invalid("造型包版本或資料夾格式不正確。")
        }
        try validateTree(folder)
        guard files.contains(id + "/thumbnail.png"),
              NSImage(contentsOf: folder.appendingPathComponent("thumbnail.png")) != nil,
              let atlas = PetAtlas(directory: folder, skin: pack.id, manifest: pack) else {
            throw PackageError.invalid("圖集、動作對應或特效資料不完整。")
        }
        if atlas.clips.values.contains(where: { $0.fx.contains(where: { $0.fx == "volt" }) }) &&
            NSImage(contentsOf: folder.appendingPathComponent("props/pod.png")) == nil {
            throw PackageError.invalid("這套角色的 Volt 特效缺少 pod.png 配件。")
        }
        let root = installedRoot ?? self.installedRoot
        let destination = root.appendingPathComponent(pack.id, isDirectory: true)
        guard bundledDirectory(pack.id, bundle: bundle) == nil, !fm.fileExists(atPath: destination.path) else {
            throw PackageError.invalid("已有相同 ID 的角色；請先替新角色使用另一個 ID。")
        }
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try fm.moveItem(at: folder, to: destination)
        return pack.id
    }
}
