import SwiftUI
import AppKit

enum Step: Int, CaseIterable {
    case importing = 1, reviewing, matching

    var title: String {
        switch self {
        case .importing: return "导入"
        case .reviewing: return "复核选片"
        case .matching: return "匹配结果"
        }
    }
}

@MainActor
final class SelectionModel: ObservableObject {
    @Published var step: Step = .importing
    @Published var separateFolders = false
    @Published var jpgFolder: URL?
    @Published var rawFolder: URL?
    @Published var extensionText = Matching.defaultExtensions.map { $0.uppercased() }.joined(separator: ", ")
    @Published private(set) var imported = ImportedPhotos(jpgs: [], raws: [])
    @Published private(set) var selection = PhotoSelection()
    @Published var currentPhoto: URL?
    @Published private(set) var matches: [Match] = []
    @Published var outputFolder: URL?
    @Published private(set) var copyResults: [CopyResult] = []
    @Published private(set) var copying = false
    @Published var error: String?

    var importReady: Bool { jpgFolder != nil && (!separateFolders || rawFolder != nil) }
    var currentIndex: Int? { imported.jpgs.firstIndex { $0.id == currentPhoto } }
    var current: Photo? { currentIndex.map { imported.jpgs[$0] } }
    var plan: [Photo] { Matching.copyPlan(matches) }

    func chooseFolder(forOutput: Bool = false) -> URL? {
        let dialog = NSOpenPanel()
        dialog.canChooseDirectories = true
        dialog.canChooseFiles = false
        dialog.allowsMultipleSelection = false
        dialog.canCreateDirectories = forOutput
        dialog.prompt = "选择文件夹"
        return dialog.runModal() == .OK ? dialog.url : nil
    }

    func load() {
        guard let jpg = jpgFolder,
              let raw = separateFolders ? rawFolder : jpgFolder else { return }
        do {
            let extensions = try Matching.parseExtensions(extensionText)
            let photos = try Matching.importPhotos(jpgFolder: jpg, rawFolder: raw, rawExtensions: extensions)
            imported = photos
            selection = PhotoSelection(photos: photos.jpgs)
            currentPhoto = photos.jpgs.first?.id
            matches = []
            copyResults = []
            step = .reviewing
        } catch {
            self.error = error.localizedDescription
        }
    }

    func toggle(_ photo: Photo) { selection.toggle(photo) }
    func selectAll() { selection.selectAll(imported.jpgs) }
    func clearSelection() { selection.clear() }

    func move(_ delta: Int) {
        guard let index = currentIndex else { return }
        let next = index + delta
        guard imported.jpgs.indices.contains(next) else { return }
        currentPhoto = imported.jpgs[next].id
    }

    func matchSelected() {
        matches = Matching.match(imported, selection: selection, previous: matches)
        copyResults = []
        step = .matching
    }

    func chooseCandidate(matchID: URL, candidate: URL?) {
        guard let index = matches.firstIndex(where: { $0.id == matchID }),
              matches[index].candidates.count > 1 else { return }
        guard candidate == nil || matches[index].candidates.contains(where: { $0.id == candidate }) else { return }
        matches[index].manualChoice = candidate
        copyResults = []
    }

    func chooseOutput() {
        if let folder = chooseFolder(forOutput: true) {
            outputFolder = folder
            copyResults = []
        }
    }

    func copy() {
        guard !copying, let output = outputFolder, !plan.isEmpty else { return }
        let files = plan
        copyResults = []
        copying = true
        Task {
            let results = await Task.detached(priority: .userInitiated) {
                SafeCopy.copy(files, to: output)
            }.value
            copyResults = results
            copying = false
        }
    }
}

