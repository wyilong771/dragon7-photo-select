import Foundation
import CryptoKit
import Darwin
import ImageIO

enum ToolError: LocalizedError {
    case invalidExtensions
    case notDirectory(String)
    case noJPG
    case notRegular(String)
    case alreadyExists(String)
    case verificationFailed
    case commitFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidExtensions: return "请输入有效的 RAW 后缀，且不能包含 JPG 或 JPEG。"
        case .notDirectory(let path): return "不是有效的文件夹：\(path)"
        case .noJPG: return "所选 JPG 文件夹中没有可读取的 JPG 或 JPEG 普通文件。"
        case .notRegular(let name): return "源文件已不存在或不是普通文件：\(name)"
        case .alreadyExists(let name): return "输出目录已存在同名文件，已跳过：\(name)"
        case .verificationFailed: return "复制内容校验失败，未生成目标文件。"
        case .commitFailed(let reason): return "无法安全写入目标文件：\(reason)"
        }
    }
}

struct Photo: Identifiable, Hashable {
    let url: URL
    var id: URL { url }
    var name: String { url.lastPathComponent }
    var stem: String {
        url.deletingPathExtension().lastPathComponent
            .folding(options: [.caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }
}

struct ImportedPhotos {
    let jpgs: [Photo]
    let raws: [Photo]
}

struct PhotoSelection {
    private(set) var retained: Set<URL> = []
    var count: Int { retained.count }

    init(photos: [Photo] = []) { selectAll(photos) }

    func contains(_ photo: Photo) -> Bool { retained.contains(photo.id) }

    mutating func toggle(_ photo: Photo) {
        if !retained.insert(photo.id).inserted { retained.remove(photo.id) }
    }

    mutating func selectAll(_ photos: [Photo]) {
        retained = Set(photos.map(\.id))
    }

    mutating func clear() { retained.removeAll() }
}

struct Match: Identifiable {
    let jpg: Photo
    let candidates: [Photo]
    var manualChoice: URL?
    var id: URL { jpg.id }

    var resolved: Photo? {
        if candidates.count == 1 { return candidates[0] }
        return candidates.first { $0.id == manualChoice }
    }

    var status: String {
        switch candidates.count {
        case 0: return "缺失"
        case 1: return "唯一"
        default: return resolved == nil ? "多候选 · 待选择" : "多候选 · 已确认"
        }
    }
}

enum Matching {
    static let jpgExtensions: Set<String> = ["jpg", "jpeg"]
    static let defaultExtensions = [
        "nef", "nrw", "arw", "srf", "sr2", "cr2", "cr3", "crw",
        "raf", "orf", "rw2", "dng", "pef", "rwl", "3fr", "fff",
        "iiq", "erf", "kdc", "dcr", "mrw", "raw", "x3f", "srw"
    ]

    static func parseExtensions(_ text: String) throws -> Set<String> {
        let separators = CharacterSet.whitespacesAndNewlines
            .union(CharacterSet(charactersIn: ",，;；"))
        let tokens = text.components(separatedBy: separators).filter { !$0.isEmpty }
        let values = tokens.map { token in
            (token.hasPrefix(".") ? String(token.dropFirst()) : token).lowercased()
        }
        let valid = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789")
        guard !values.isEmpty, values.allSatisfy({
            !$0.isEmpty && $0.unicodeScalars.allSatisfy { valid.contains($0) }
        }) else { throw ToolError.invalidExtensions }
        let extensions = Set(values)
        guard extensions.isDisjoint(with: jpgExtensions) else { throw ToolError.invalidExtensions }
        return extensions
    }

    static func importPhotos(jpgFolder: URL, rawFolder: URL,
                             rawExtensions: Set<String>) throws -> ImportedPhotos {
        let jpgs = try scan(jpgFolder, extensions: jpgExtensions)
        guard !jpgs.isEmpty else { throw ToolError.noJPG }
        let raws = try scan(rawFolder, extensions: rawExtensions)
        return ImportedPhotos(jpgs: jpgs, raws: raws)
    }

    static func scan(_ folder: URL, extensions: Set<String>) throws -> [Photo] {
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: folder.path, isDirectory: &isDirectory),
              isDirectory.boolValue else { throw ToolError.notDirectory(folder.path) }

        let urls = try fileManager.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles])
        return try urls.compactMap { url -> Photo? in
            guard extensions.contains(url.pathExtension.lowercased()) else { return nil }
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else { return nil }
            return Photo(url: url.standardizedFileURL)
        }.sorted { lhs, rhs in
            let order = lhs.name.localizedStandardCompare(rhs.name)
            return order == .orderedSame ? lhs.name < rhs.name : order == .orderedAscending
        }
    }

    static func match(_ imported: ImportedPhotos, selection: PhotoSelection,
                      previous: [Match] = []) -> [Match] {
        let byStem = Dictionary(grouping: imported.raws, by: \.stem)
        let choices = Dictionary(uniqueKeysWithValues: previous.map { ($0.id, $0.manualChoice) })
        return imported.jpgs.filter { selection.contains($0) }.map { jpg in
            let candidates = byStem[jpg.stem] ?? []
            let previousChoice = choices[jpg.id] ?? nil
            let manual = candidates.first { $0.id == previousChoice }?.id
            return Match(jpg: jpg, candidates: candidates, manualChoice: manual)
        }
    }

    static func copyPlan(_ matches: [Match]) -> [Photo] {
        var seen = Set<URL>()
        return matches.compactMap(\.resolved).filter { seen.insert($0.id).inserted }
    }
}

// ImageIO generates orientation-correct, downsampled previews directly from local JPEGs.
func jpegPreview(_ url: URL, maxPixelSize: Int) -> CGImage? {
    let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
    guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions) else { return nil }
    let options: [CFString: Any] = [
        kCGImageSourceCreateThumbnailFromImageAlways: true,
        kCGImageSourceCreateThumbnailWithTransform: true,
        kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        kCGImageSourceShouldCacheImmediately: true
    ]
    return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
}

struct CopyResult: Identifiable {
    let source: Photo
    let destination: URL
    let error: String?
    var id: URL { source.id }
    var succeeded: Bool { error == nil }
}

enum SafeCopy {
    // Streaming SHA-256 avoids loading an entire large RAW into memory.
    static func digest(_ url: URL) throws -> SHA256.Digest {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let data = try handle.read(upToCount: 1024 * 1024), !data.isEmpty {
            hash.update(data: data)
        }
        return hash.finalize()
    }

    static func copy(_ plan: [Photo], to folder: URL) -> [CopyResult] {
        plan.map { photo in
            let target = folder.appendingPathComponent(photo.name, isDirectory: false)
            do {
                try copyOne(photo.url, to: target)
                return CopyResult(source: photo, destination: target, error: nil)
            } catch {
                return CopyResult(source: photo, destination: target, error: error.localizedDescription)
            }
        }
    }

    private static func isRegularFile(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFREG
    }

    private static func copyOne(_ source: URL, to target: URL) throws {
        let fm = FileManager.default
        guard isRegularFile(source) else { throw ToolError.notRegular(source.lastPathComponent) }

        var info = stat()
        if lstat(target.path, &info) == 0 {
            throw ToolError.alreadyExists(target.lastPathComponent)
        }
        let staging = target.deletingLastPathComponent()
            .appendingPathComponent(".rawextract-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: staging) }

        let stagedFile = staging.appendingPathComponent("raw")
        try fm.copyItem(at: source, to: stagedFile)
        guard isRegularFile(source), isRegularFile(stagedFile),
              try digest(source) == digest(stagedFile) else {
            throw ToolError.verificationFailed
        }

        // Publish only after verification. RENAME_EXCL atomically refuses an existing target.
        let result = renamex_np(stagedFile.path, target.path, UInt32(RENAME_EXCL))
        guard result == 0 else {
            let code = errno
            if code == EEXIST || code == ENOTEMPTY {
                throw ToolError.alreadyExists(target.lastPathComponent)
            }
            throw ToolError.commitFailed(NSError(domain: NSPOSIXErrorDomain, code: Int(code)).localizedDescription)
        }
    }
}
