import AppKit
import UniformTypeIdentifiers

/// Icons for the built-in actions. Most come from the Lucide icon set (ISC
/// license, see THIRD_PARTY_LICENSES.txt at the repository root). Folder rows
/// use the system folder artwork, and the destructive action uses the system
/// red, so those two read like the rest of macOS. The files are loaded once,
/// off the main thread: Finder builds the menu on its main thread every time it
/// opens, and a cold load of every icon costs about 13 ms, which the menu itself
/// must not pay.
enum ActionIcons {
    /// The icon file of each action ID or shortcut kind, without the extension.
    /// Keep it in step with MenuActions.defaultOrder.
    static let names: [String: String] = [
        "new-file": "new-file",
        "new-folder": "new-folder",
        "new-template": "new-template",
        "paste-as-file": "clipboard-paste",
        "add-template": "add-template",
        "copy-path": "copy-path",
        "copy-terminal-path": "open-terminal",
        "copy-relative-path": "copy-path",
        "copy-markdown-link": "copy-path",
        "copy-content": "file-text",
        "copy-name": "copy-name",
        "copy-basename": "copy-basename",
        "copy-to": "copy-to",
        "move-to": "move-to",
        "open-terminal": "open-terminal",
        "zip": "zip",
        "unzip": "unzip",
        "unzip-to-folder": "unzip",
        "hash": "hash",
        "compare-hash": "compare-hash",
        "chmod-x": "play",
        "toggle-hidden": "toggle-hidden",
        "delete-permanently": "delete-permanently",
        "favorite-folders": "favorite-folders",
        // Shortcut kinds. "type" and "template" use the file type icon instead.
        "app": "app",
        "folder": "folder",
        // The menu of the app itself: a pointer clicking, the right-click idea.
        "menu": "menu",
        // Not an action of its own: the "Choose Another Folder…" row uses the
        // folder artwork, so every row in that submenu keeps one icon column.
        "choose-folder": "folder",
    ]

    private static var cache: [String: NSImage] = [:]
    private static let lock = NSLock()

    /// Loads every icon into the cache. The extension calls it from init on a
    /// background queue; tests pass the source folder, which is not bundled.
    static func warm(from root: URL? = nil) {
        let folder = root ?? Bundle(for: FinderSyncExtension.self).resourceURL?
            .appendingPathComponent("ActionIcons")
        guard let folder, FileManager.default.fileExists(atPath: folder.path) else { return }
        var loaded: [String: NSImage] = [:]
        for name in Set(names.values) {
            guard let image = NSImage(contentsOf: folder.appendingPathComponent("\(name).svg")) else { continue }
            image.size = NSSize(width: 16, height: 16)
            image.isTemplate = true
            loaded[name] = image
        }
        if let folder = NSWorkspace.shared.icon(for: .folder).copy() as? NSImage {
            folder.size = NSSize(width: 16, height: 16)
            folder.isTemplate = false
            loaded["folder"] = folder
        }
        if let delete = loaded["delete-permanently"] {
            loaded["delete-permanently"] = tinted(delete, color: .systemRed)
        }
        lock.lock()
        cache = loaded
        lock.unlock()
    }

    /// Draws a template image in one fixed color. The drawing handler runs when
    /// Finder renders the menu, so the system color resolves in the current
    /// appearance instead of being frozen when the extension starts.
    private static func tinted(_ image: NSImage, color: NSColor) -> NSImage {
        let tinted = NSImage(size: image.size, flipped: false) { rect in
            image.draw(in: rect, from: NSRect(origin: .zero, size: image.size),
                       operation: .sourceOver, fraction: 1)
            color.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        tinted.isTemplate = false
        return tinted
    }

    /// The icon of an action, or nil while the cache is still empty.
    static func image(for id: String) -> NSImage? {
        guard let name = names[id] else { return nil }
        lock.lock()
        defer { lock.unlock() }
        return cache[name]
    }
}

/// Icons for file types in the New File submenu, bundled from internal/catalog/icons.
/// Loaded once off the main thread so opening the menu on a folder does not parse SVGs
/// on every right-click. Template treatment is kept for monochrome document types so they
/// follow appearance changes.
enum FileIcons {
    private static let templateIDs: Set<String> = ["txt", "md", "rtf"]
    private static var cache: [String: NSImage] = [:]
    private static var missing: Set<String> = []
    private static var warmed = false
    private static var fallbackImage: NSImage?
    private static let lock = NSLock()

    /// Loads every bundled file type icon into the cache. The extension calls it from init
    /// on a background queue; tests pass the source folder, which is not bundled.
    static func warm(from root: URL? = nil) {
        let folder = root ?? Bundle(for: FinderSyncExtension.self).resourceURL?
            .appendingPathComponent("FileIcons")
        guard let folder,
              let urls = try? FileManager.default.contentsOfDirectory(
                  at: folder,
                  includingPropertiesForKeys: nil,
                  options: [.skipsHiddenFiles]
              ) else { return }
        var loaded: [String: NSImage] = [:]
        for url in urls where url.pathExtension.lowercased() == "svg" {
            let id = url.deletingPathExtension().lastPathComponent.lowercased()
            guard !id.isEmpty, let image = loadImage(from: url, id: id) else { continue }
            loaded[id] = image
        }
        let fallback = NSImage(systemSymbolName: "doc", accessibilityDescription: nil)
        lock.lock()
        cache = loaded
        missing.removeAll()
        warmed = true
        fallbackImage = fallback
        lock.unlock()
    }

    /// Returns the cached icon for a file extension, or the generic document symbol.
    static func image(for ext: String) -> NSImage? {
        let id = ext.lowercased()
        lock.lock()
        if let cached = cache[id] {
            lock.unlock()
            return cached
        }
        if warmed || missing.contains(id) {
            let fallback = fallbackLocked()
            lock.unlock()
            return fallback
        }
        lock.unlock()

        let loaded: NSImage?
        if !id.isEmpty,
           let url = Bundle(for: FinderSyncExtension.self).url(
               forResource: id, withExtension: "svg", subdirectory: "FileIcons"
           ) {
            loaded = loadImage(from: url, id: id)
        } else {
            loaded = nil
        }

        lock.lock()
        if let cached = cache[id] {
            lock.unlock()
            return cached
        }
        if let loaded {
            cache[id] = loaded
            lock.unlock()
            return loaded
        }
        missing.insert(id)
        let fallback = fallbackLocked()
        lock.unlock()
        return fallback
    }

    static func reset() {
        lock.lock()
        cache.removeAll()
        missing.removeAll()
        warmed = false
        fallbackImage = nil
        lock.unlock()
    }

    private static func fallbackLocked() -> NSImage? {
        if fallbackImage == nil {
            fallbackImage = NSImage(systemSymbolName: "doc", accessibilityDescription: nil)
        }
        return fallbackImage
    }

    private static func loadImage(from url: URL, id: String) -> NSImage? {
        guard let image = NSImage(contentsOf: url) else { return nil }
        image.size = NSSize(width: 16, height: 16)
        image.isTemplate = templateIDs.contains(id)
        return image
    }
}

/// The icons of the apps that the "Open With" items name. Each app's own artwork
/// is used, not a generic glyph, so the menu matches the app list in settings.
/// Warmed off the main thread for configured apps, pruned when apps are removed,
/// and negative lookups expire so newly installed apps can be picked up.
enum ProgramIcons {
    private struct Entry {
        let image: NSImage?
        let recordedAt: Date
    }

    static let negativeCacheTTL: TimeInterval = 60
    private static var cache: [String: Entry] = [:]
    private static let lock = NSLock()

    static func image(for program: String, now: Date = Date()) -> NSImage? {
        if let hit = cachedImage(for: program, now: now) {
            return hit
        }
        var found: NSImage?
        if let appURL = applicationURL(for: program) {
            let icon = NSWorkspace.shared.icon(forFile: appURL.path)
            icon.size = NSSize(width: 16, height: 16)
            found = icon
        }
        lock.lock()
        if let existing = cache[program], isFresh(existing, now: now) {
            let image = existing.image
            lock.unlock()
            return image
        }
        cache[program] = Entry(image: found, recordedAt: now)
        lock.unlock()
        return found
    }

    /// Warms icons for the configured programs off the main thread.
    static func warm(programs: [String], now: Date = Date()) {
        var seen = Set<String>()
        for program in programs where !program.isEmpty && seen.insert(program).inserted {
            _ = image(for: program, now: now)
        }
    }

    /// Drops cached entries for programs no longer in the active config.
    static func prune(keeping programs: Set<String>) {
        lock.lock()
        cache = cache.filter { programs.contains($0.key) }
        lock.unlock()
    }

    static func hasCachedEntry(for program: String, at now: Date = Date()) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = cache[program] else { return false }
        return isFresh(entry, now: now)
    }

    static func reset() {
        lock.lock()
        cache.removeAll()
        lock.unlock()
    }

    private static func cachedImage(for program: String, now: Date) -> NSImage?? {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = cache[program], isFresh(entry, now: now) else { return nil }
        return .some(entry.image)
    }

    private static func isFresh(_ entry: Entry, now: Date) -> Bool {
        entry.image != nil || now.timeIntervalSince(entry.recordedAt) < negativeCacheTTL
    }

    private static func applicationURL(for program: String) -> URL? {
        if program == "Finder",
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.finder") {
            return url
        }
        let targetName = "\(program).app"
        let fm = FileManager.default
        var roots = [
            URL(fileURLWithPath: "/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Applications", isDirectory: true),
            URL(fileURLWithPath: "/System/Library/CoreServices", isDirectory: true),
        ]
        if let entry = getpwuid(getuid()) {
            let home = String(cString: entry.pointee.pw_dir)
            roots.append(URL(fileURLWithPath: home, isDirectory: true).appendingPathComponent("Applications", isDirectory: true))
        }
        for root in roots {
            let direct = root.appendingPathComponent(targetName, isDirectory: true)
            if fm.fileExists(atPath: direct.path) {
                return direct
            }
            guard let children = try? fm.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            for child in children where child.pathExtension != "app" {
                let nested = child.appendingPathComponent(targetName, isDirectory: true)
                if fm.fileExists(atPath: nested.path) {
                    return nested
                }
            }
        }
        return nil
    }
}
