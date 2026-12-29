import Foundation

/// Locates the settings that the main app writes to ~/Library/Application Support/RightClick/.
/// The extension is sandboxed, so NSHomeDirectory() points at its container. getpwuid returns
/// the real home directory. The temporary-exception entitlement in
/// RightClickFinderSync.entitlements grants read-only access to this folder.
enum AppSupportFiles {
    /// The RightClick folder in the real home directory.
    static var directory: URL? {
        guard let entry = getpwuid(getuid()) else { return nil }
        let home = String(cString: entry.pointee.pw_dir)
        return URL(fileURLWithPath: home, isDirectory: true)
            .appendingPathComponent("Library/Application Support/RightClick", isDirectory: true)
    }
}

/// Lightweight metadata snapshot used to detect file edits, atomic replacements,
/// and deletions with a single stat() call.
struct FileFingerprint: Equatable {
    let device: dev_t
    let inode: ino_t
    let size: off_t
    let modifiedSeconds: Int
    let modifiedNanoseconds: Int
    let changedSeconds: Int
    let changedNanoseconds: Int

    static func of(_ url: URL) -> FileFingerprint? {
        var info = stat()
        guard stat(url.path, &info) == 0 else { return nil }
        return FileFingerprint(
            device: info.st_dev,
            inode: info.st_ino,
            size: info.st_size,
            modifiedSeconds: info.st_mtimespec.tv_sec,
            modifiedNanoseconds: info.st_mtimespec.tv_nsec,
            changedSeconds: info.st_ctimespec.tv_sec,
            changedNanoseconds: info.st_ctimespec.tv_nsec
        )
    }
}

/// Caches a decoded JSON file in memory and reloads whenever its stat() fingerprint changes.
final class CachedJSONFile<Value: Decodable> {
    private let lock = NSLock()
    private var cachedURL: URL?
    private var fingerprint: FileFingerprint?
    private var value: Value?
    private var decodes = 0

    var decodeCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return decodes
    }

    func load(from url: URL?) -> Value? {
        guard let url else {
            reset()
            return nil
        }
        guard let current = FileFingerprint.of(url) else {
            lock.lock()
            if cachedURL == url {
                fingerprint = nil
                value = nil
            }
            lock.unlock()
            return nil
        }

        lock.lock()
        if cachedURL == url, fingerprint == current {
            let hit = value
            lock.unlock()
            return hit
        }
        lock.unlock()

        let decoded: Value?
        if let data = try? Data(contentsOf: url) {
            decoded = try? JSONDecoder().decode(Value.self, from: data)
        } else {
            decoded = nil
        }

        let after = FileFingerprint.of(url)
        lock.lock()
        decodes += 1
        if after == current {
            cachedURL = url
            fingerprint = current
            value = decoded
        } else if cachedURL == url {
            fingerprint = nil
            value = nil
        }
        lock.unlock()
        return decoded
    }

    func reset() {
        lock.lock()
        cachedURL = nil
        fingerprint = nil
        value = nil
        decodes = 0
        lock.unlock()
    }
}

/// One entry of the menuItems array in config.json.
struct MenuItemSetting: Decodable {
    let id: String
    let enabled: Bool
    let location: String?
    var label: String? = nil
}

struct FavoriteFolderSetting: Decodable {
    let id: String
    let path: String
    let label: String
    let enabled: Bool
}

/// One entry of the fileTypes array in config.json.
struct FileTypeSetting: Decodable {
    let id: String
    let label: String
    let ext: String
    let location: String // kept for older config files; the menu ignores it
    var enabled: Bool? = nil

    private enum CodingKeys: String, CodingKey {
        case id, label, location, enabled
        case ext = "extension"
    }

    /// The name the menu shows. A built-in type stores no label, so its name follows the
    /// language Finder shows. Any other type without a label shows its extension.
    var displayLabel: String {
        if !label.isEmpty { return label }
        switch id {
        case "word": return Localized.text("finder.type.word")
        case "excel": return Localized.text("finder.type.excel")
        case "powerpoint": return Localized.text("finder.type.powerpoint")
        case "wps-document": return Localized.text("finder.type.wpsDocument")
        case "wps-spreadsheet": return Localized.text("finder.type.wpsSpreadsheet")
        case "wps-presentation": return Localized.text("finder.type.wpsPresentation")
        case "rtf": return Localized.text("finder.type.rtf")
        case "text": return Localized.text("finder.type.text")
        default: return ext
        }
    }
}

enum FileTypeLocation {
    static let hidden = "hidden"
    static let submenu = "submenu"
    static let main = "main"
}

enum FileTypes {
    /// The built-in text types. Keep this order and these IDs in sync with
    /// config.defaultFileTypes in Go.
    static let defaults: [FileTypeSetting] = [
        FileTypeSetting(id: "word", label: "", ext: "docx", location: FileTypeLocation.submenu),
        FileTypeSetting(id: "excel", label: "", ext: "xlsx", location: FileTypeLocation.submenu),
        FileTypeSetting(id: "powerpoint", label: "", ext: "pptx", location: FileTypeLocation.submenu),
        FileTypeSetting(id: "wps-document", label: "", ext: "docx", location: FileTypeLocation.submenu),
        FileTypeSetting(id: "wps-spreadsheet", label: "", ext: "xlsx", location: FileTypeLocation.submenu),
        FileTypeSetting(id: "wps-presentation", label: "", ext: "pptx", location: FileTypeLocation.submenu),
        FileTypeSetting(id: "rtf", label: "", ext: "rtf", location: FileTypeLocation.submenu),
        FileTypeSetting(id: "text", label: "", ext: "txt", location: FileTypeLocation.submenu),
        FileTypeSetting(id: "markdown", label: "Markdown", ext: "md", location: FileTypeLocation.submenu),
        FileTypeSetting(id: "json", label: "JSON", ext: "json", location: FileTypeLocation.submenu),
        FileTypeSetting(id: "csv", label: "CSV", ext: "csv", location: FileTypeLocation.submenu),
        FileTypeSetting(id: "html", label: "HTML", ext: "html", location: FileTypeLocation.submenu),
        FileTypeSetting(id: "css", label: "CSS", ext: "css", location: FileTypeLocation.submenu),
        FileTypeSetting(id: "javascript", label: "JavaScript", ext: "js", location: FileTypeLocation.submenu),
        FileTypeSetting(id: "swift", label: "Swift", ext: "swift", location: FileTypeLocation.submenu),
        FileTypeSetting(id: "python", label: "Python", ext: "py", location: FileTypeLocation.submenu),
        FileTypeSetting(id: "go", label: "Go", ext: "go", location: FileTypeLocation.submenu),
        FileTypeSetting(id: "rust", label: "Rust", ext: "rs", location: FileTypeLocation.submenu),
        FileTypeSetting(id: "java", label: "Java", ext: "java", location: FileTypeLocation.submenu),
        FileTypeSetting(id: "c", label: "C", ext: "c", location: FileTypeLocation.submenu),
        FileTypeSetting(id: "cpp", label: "C++", ext: "cpp", location: FileTypeLocation.submenu),
        FileTypeSetting(id: "sql", label: "SQL", ext: "sql", location: FileTypeLocation.submenu),
        FileTypeSetting(id: "typescript", label: "TypeScript", ext: "ts", location: FileTypeLocation.submenu),
        FileTypeSetting(id: "shell", label: "Shell", ext: "sh", location: FileTypeLocation.submenu),
    ]

    /// Returns the configured types in their saved order, appending defaults
    /// introduced in a newer version. Duplicate IDs from a damaged config are
    /// ignored.
    static func resolved(from settings: [FileTypeSetting]?) -> [FileTypeSetting] {
        var seen = Set<String>()
        var types: [FileTypeSetting] = []
        for entry in settings ?? [] where !entry.id.isEmpty && !seen.contains(entry.id) {
            seen.insert(entry.id)
            types.append(entry)
        }
        for entry in defaults where !seen.contains(entry.id) {
            types.append(entry)
        }
        return types
    }

    /// The types that belong in the New File submenu. The stored location is
    /// ignored: file types always live inside that submenu.
    static func enabled(_ types: [FileTypeSetting]) -> [FileTypeSetting] {
        types.filter { $0.enabled != false && $0.location != FileTypeLocation.hidden }
    }
}

/// The parts of config.json that the extension reads. Other keys are ignored.
struct AppConfig: Decodable {
    /// "en", "zh-Hans", "zh-Hant", or nil and empty for the system language.
    let language: String?
    let menuItems: [MenuItemSetting]?
    let fileTypes: [FileTypeSetting]?
    let editors: [String]?
    let programs: [String]?
    let terminals: [String]?
    let favoriteFolders: [FavoriteFolderSetting]?

    private static let fileCache = CachedJSONFile<AppConfig>()

    /// Older files kept editors and terminals separately; merge them until the
    /// app rewrites the file with one program list.
    var resolvedPrograms: [String] {
        programs ?? ((editors ?? []) + (terminals ?? []))
    }

    /// Returns nil when config.json is missing or cannot be decoded.
    /// Reuses the cached value while the file's metadata is unchanged.
    static func load(from url: URL? = nil) -> AppConfig? {
        let target = url ?? AppSupportFiles.directory?.appendingPathComponent("config.json")
        return fileCache.load(from: target)
    }
}

/// One item of templates.json, which is an array of {"name": ..., "content": ...} objects.
/// The menu needs only the name. The main app reads the content.
struct TemplateEntry: Decodable {
    let name: String
    let disabled: Bool?
    let location: String? // kept for older files; templates stay inside New File
    let label: String?
}

enum Templates {
    private static let fileCache = CachedJSONFile<[TemplateEntry]>()

    /// Returns an empty list when templates.json is missing or cannot be decoded.
    /// Reuses the cached list while the file's metadata is unchanged.
    static func load(from url: URL? = nil) -> [TemplateEntry] {
        let target = url ?? AppSupportFiles.directory?.appendingPathComponent("templates.json")
        return fileCache.load(from: target) ?? []
    }
}

/// Action IDs. Each ID is also the action name in the rightclick:// URL.
enum MenuActions {
    /// Groups define the default order. Saved entries follow the user's order.
    static let groups: [[String]] = [
        ["new-file", "new-folder", "new-template", "paste-as-file"],
        ["copy-path", "copy-name", "copy-basename", "copy-content", "copy-to", "move-to", "copy-terminal-path", "copy-relative-path", "copy-markdown-link"],
        ["open-terminal"],
        ["zip", "unzip", "unzip-to-folder", "hash"],
        ["compare-hash"],
        ["chmod-x"],
        ["toggle-hidden"],
        ["delete-permanently"],
        ["add-template"],
    ]

    /// Every ID in default order. It is also the order used when config.json is missing.
    static let defaultOrder: [String] = MenuActions.groups.flatMap { $0 }

    /// Actions that start switched off. Like the Go side's defaultOffMenuIDs, they stay out of
    /// the menu until the user turns them on.
    static let defaultOff: Set<String> = [
        "delete-permanently", "open-terminal", "add-template",
        "copy-terminal-path", "copy-relative-path", "copy-markdown-link", "chmod-x",
    ]

    /// The IDs to show, in display order, from the menuItems array. Entries with enabled = false
    /// are dropped. An ID missing from the array (for example, one added in a later version)
    /// stays enabled and follows the listed IDs in default order.
    static func enabledIDs(from settings: [MenuItemSetting]?) -> [String] {
        var listed = Set<String>()
        var ids: [String] = []
        for setting in settings ?? [] where (defaultOrder.contains(setting.id) || setting.id == "favorite-folders" ||
            ["type:", "template:", "app:", "folder:"].contains(where: { setting.id.hasPrefix($0) })) && !listed.contains(setting.id) {
            listed.insert(setting.id)
            if setting.enabled {
                ids.append(setting.id)
            }
        }
        ids += defaultOrder.filter { !listed.contains($0) && !defaultOff.contains($0) }
        return ids
    }
}
