import SwiftUI
import AppKit

private let accent = Color(red: 0.40, green: 0.72, blue: 0.97)
private let panel = Color.white.opacity(0.055)
private let panelBorder = Color.white.opacity(0.10)

@main
struct SelectionApp: App {
    @StateObject private var model = SelectionModel()

    var body: some Scene {
        WindowGroup("Dragon7选片助手") {
            ToolView(model: model)
                .frame(minWidth: 960, minHeight: 660)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 1180, height: 780)
    }
}

struct ToolView: View {
    @ObservedObject var model: SelectionModel

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            switch model.step {
            case .importing: ImportView(model: model)
            case .reviewing: ReviewView(model: model)
            case .matching: MatchView(model: model)
            }
        }
        .padding(.horizontal, 24)
        .background(Color(nsColor: .windowBackgroundColor))
        .tint(accent)
        .alert("操作未完成", isPresented: Binding(
            get: { model.error != nil },
            set: { if !$0 { model.error = nil } }
        )) {
            Button("好") { model.error = nil }
        } message: {
            Text(model.error ?? "")
        }
    }

    private var header: some View {
        HStack(spacing: 18) {
            Image(systemName: "photo.stack")
                .font(.system(size: 29, weight: .medium))
                .foregroundStyle(accent)
            VStack(alignment: .leading, spacing: 3) {
                Text("Dragon7选片助手").font(.system(size: 21, weight: .semibold))
                Text("摄影选片与 RAW 提取").font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            ForEach(Step.allCases, id: \.self) { step in
                HStack(spacing: 8) {
                    Text("\(step.rawValue)")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 23, height: 23)
                        .background(model.step == step ? accent : panel, in: Circle())
                        .foregroundStyle(model.step == step ? Color.black : Color.secondary)
                    Text(step.title)
                        .font(.system(size: 13, weight: model.step == step ? .semibold : .regular))
                        .foregroundStyle(model.step == step ? Color.primary : Color.secondary)
                }
                if step != .matching {
                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.vertical, 18)
    }
}

struct FolderField: View {
    let label: String
    let url: URL?
    let title: String
    let action: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label).font(.subheadline.weight(.medium))
            HStack(spacing: 12) {
                Image(systemName: url == nil ? "folder" : "folder.fill")
                    .foregroundStyle(url == nil ? Color.secondary : accent)
                    .font(.title3)
                Text(url?.path ?? "尚未选择文件夹")
                    .font(.system(size: 13))
                    .foregroundStyle(url == nil ? .secondary : .primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(url?.path ?? "")
                    .textSelection(.enabled)
                Spacer(minLength: 8)
                Button(title, action: action)
            }
            .padding(13)
            .background(panel, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(panelBorder))
        }
    }
}

struct ImportView: View {
    @ObservedObject var model: SelectionModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 25) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("导入照片").font(.system(size: 30, weight: .semibold))
                    Text("选择 JPG 和相机原始文件所在的目录。")
                        .foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 14) {
                    Text("文件夹位置").font(.headline)
                    Picker("文件夹位置", selection: $model.separateFolders) {
                        Text("同一文件夹").tag(false)
                        Text("分别选择 JPG / RAW").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    FolderField(label: model.separateFolders ? "JPG 文件夹" : "JPG 与 RAW 文件夹",
                                url: model.jpgFolder, title: "选择文件夹") {
                        if let folder = model.chooseFolder() { model.jpgFolder = folder }
                    }
                    if model.separateFolders {
                        FolderField(label: "RAW 文件夹", url: model.rawFolder, title: "选择文件夹") {
                            if let folder = model.chooseFolder() { model.rawFolder = folder }
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Text("RAW 后缀").font(.headline)
                        Spacer()
                        Button("恢复默认") {
                            model.extensionText = Matching.defaultExtensions.map { $0.uppercased() }.joined(separator: ", ")
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(accent)
                    }
                    TextEditor(text: $model.extensionText)
                        .font(.system(size: 13, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .padding(8)
                        .frame(height: 72)
                        .background(panel, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(panelBorder))
                        .accessibilityLabel("RAW 后缀")
                    Text("可以添加后缀，以逗号或空格分隔。仅识别所选目录中的普通文件。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Label("照片仅在本机读取", systemImage: "lock.shield")
                        .foregroundStyle(.secondary)
                        .font(.callout)
                    Spacer()
                    Button("导入并开始选片") { model.load() }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .disabled(!model.importReady)
                }
            }
            .frame(maxWidth: 690)
            .padding(.vertical, 36)
            .frame(maxWidth: .infinity)
        }
    }
}

@MainActor
final class JPEGLoader: ObservableObject {
    @Published private(set) var image: CGImage?
    @Published private(set) var failed = false

    func load(url: URL, maxPixels: Int) async {
        image = nil
        failed = false
        let result = await Task.detached(priority: .userInitiated) {
            jpegPreview(url, maxPixelSize: maxPixels)
        }.value
        guard !Task.isCancelled else { return }
        image = result
        failed = result == nil
    }
}

struct JPEGView: View {
    let photo: Photo
    let maxPixels: Int
    @StateObject private var loader = JPEGLoader()

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black.opacity(0.70)
                if let image = loader.image {
                    Image(decorative: image, scale: 1, orientation: .up)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .clipped()
                } else if loader.failed {
                    VStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle")
                        Text("无法读取 JPG").font(.caption)
                    }
                    .foregroundStyle(.secondary)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
        }
        .task(id: photo.id) {
            await loader.load(url: photo.url, maxPixels: maxPixels)
        }
        .accessibilityLabel(photo.name)
    }
}

struct PhotoCard: View {
    let photo: Photo
    let active: Bool
    let retained: Bool
    let show: () -> Void
    let toggle: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Button(action: show) {
                JPEGView(photo: photo, maxPixels: 360)
                    .frame(height: 102)
                    .clipShape(RoundedRectangle(cornerRadius: 5))
                    .opacity(retained ? 1 : 0.55)
            }
            .buttonStyle(.plain)
            .help("预览 \(photo.name)")
            Text(photo.name)
                .font(.caption.monospaced())
                .lineLimit(1)
                .truncationMode(.middle)
                .help(photo.name)
            Button(action: toggle) {
                Label(retained ? "保留" : "已取消",
                      systemImage: retained ? "checkmark.circle.fill" : "circle")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(retained ? accent : Color.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .help(retained ? "取消保留" : "保留此照片")
        }
        .padding(7)
        .background(active ? accent.opacity(0.12) : panel, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(active ? accent : panelBorder, lineWidth: active ? 1.5 : 1))
    }
}

struct ReviewView: View {
    @ObservedObject var model: SelectionModel
    private let columns = [GridItem(.adaptive(minimum: 124), spacing: 10)]

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("复核选片").font(.system(size: 26, weight: .semibold))
                    Text("JPG \(model.imported.jpgs.count) 张  ·  RAW 候选文件 \(model.imported.raws.count) 个")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Text("已保留 \(model.selection.count) / \(model.imported.jpgs.count) 张")
                    .font(.headline).foregroundStyle(accent)
            }
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 9) {
                    HStack {
                        Text("全部照片").font(.headline)
                        Spacer()
                        Button("全选") { model.selectAll() }
                        Button("清空") { model.clearSelection() }
                    }
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVGrid(columns: columns, spacing: 10) {
                                ForEach(model.imported.jpgs) { photo in
                                    PhotoCard(photo: photo, active: model.currentPhoto == photo.id,
                                              retained: model.selection.contains(photo)) {
                                        model.currentPhoto = photo.id
                                    } toggle: {
                                        model.toggle(photo)
                                    }
                                    .id(photo.id)
                                }
                            }
                            .padding(2)
                        }
                        .onChange(of: model.currentPhoto) { newValue in
                            if let id = newValue { proxy.scrollTo(id) }
                        }
                    }
                }
                .frame(minWidth: 290, idealWidth: 335, maxWidth: 365)
                VStack(alignment: .leading, spacing: 12) {
                    if let photo = model.current {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(photo.name).font(.headline.monospaced()).lineLimit(1)
                                Text("第 \((model.currentIndex ?? 0) + 1) / \(model.imported.jpgs.count) 张")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button {
                                model.toggle(photo)
                            } label: {
                                Label(model.selection.contains(photo) ? "已保留" : "点击保留",
                                      systemImage: model.selection.contains(photo) ? "checkmark.circle.fill" : "circle")
                            }
                            .controlSize(.large)
                            .tint(model.selection.contains(photo) ? accent : .secondary)
                        }
                        JPEGView(photo: photo, maxPixels: 2000)
                            .id(photo.id)
                            .frame(minHeight: 230, maxHeight: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                        HStack {
                            Button { model.move(-1) } label: { Label("上一张", systemImage: "chevron.left") }
                                .disabled(model.currentIndex == 0)
                            Spacer()
                            Button { model.move(1) } label: { Label("下一张", systemImage: "chevron.right") }
                                .disabled(model.currentIndex == model.imported.jpgs.count - 1)
                        }
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(panel, in: RoundedRectangle(cornerRadius: 12))
            }
            HStack {
                Button("返回导入") { model.step = .importing }
                    .controlSize(.large)
                Spacer()
                Text("仅为保留的照片查找 RAW 文件").font(.callout).foregroundStyle(.secondary)
                Button("匹配保留照片") { model.matchSelected() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(model.selection.count == 0)
            }
        }
        .padding(.vertical, 18)
    }
}

struct MatchView: View {
    @ObservedObject var model: SelectionModel

    private var unique: Int { model.matches.filter { $0.candidates.count == 1 }.count }
    private var missing: Int { model.matches.filter { $0.candidates.isEmpty }.count }
    private var multiple: Int { model.matches.filter { $0.candidates.count > 1 }.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text("匹配结果").font(.system(size: 26, weight: .semibold))
                    Text("按不含后缀的文件名精确匹配，忽略大小写。")
                        .foregroundStyle(.secondary).font(.callout)
                }
                Spacer()
                Text("保留 JPG \(model.matches.count) 张").font(.headline)
            }
            HStack(spacing: 12) {
                summary("唯一匹配", unique, "checkmark.circle", .green)
                summary("缺失 RAW", missing, "exclamationmark.circle", .orange)
                summary("多候选", multiple, "list.bullet.circle", accent)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Text("JPG 文件").frame(width: 190, alignment: .leading)
                        Text("状态").frame(width: 135, alignment: .leading)
                        Text("RAW 文件 / 人工选择")
                        Spacer()
                    }
                    .foregroundStyle(.secondary)
                    .font(.caption.weight(.semibold))
                    .padding(10)
                    Divider()
                    ForEach(model.matches) { match in
                        HStack(spacing: 10) {
                            Text(match.jpg.name)
                                .font(.system(size: 13, design: .monospaced))
                                .frame(width: 190, alignment: .leading)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .help(match.jpg.name)
                            Text(match.status)
                                .foregroundStyle(match.candidates.isEmpty ? .orange :
                                    (match.resolved == nil ? accent : .green))
                                .font(.callout)
                                .frame(width: 135, alignment: .leading)
                            if match.candidates.count > 1 {
                                Picker("选择 RAW", selection: Binding<URL?>(
                                    get: { match.manualChoice },
                                    set: { model.chooseCandidate(matchID: match.id, candidate: $0) }
                                )) {
                                    Text("暂不复制（请选择）").tag(nil as URL?)
                                    ForEach(match.candidates) { candidate in
                                        Text(candidate.name).tag(Optional(candidate.id))
                                    }
                                }
                                .labelsHidden()
                                .accessibilityLabel("为 \(match.jpg.name) 选择 RAW")
                            } else {
                                Text(match.resolved?.name ?? "没有同名 RAW")
                                    .font(.system(size: 13, design: .monospaced))
                                    .foregroundStyle(match.resolved == nil ? .secondary : .primary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(10)
                        Divider()
                    }
                }
                .padding(.horizontal, 2)
            }
            .frame(minHeight: 100, maxHeight: .infinity)
            .background(panel, in: RoundedRectangle(cornerRadius: 9))
            FolderField(label: "输出目录", url: model.outputFolder, title: "选择输出目录") {
                model.chooseOutput()
            }
            HStack {
                Label("保留 RAW 原文件名，已有同名文件会跳过", systemImage: "lock.shield")
                    .foregroundStyle(.secondary).font(.callout)
                Spacer()
                Text("可复制 \(model.plan.count) 个 RAW").foregroundStyle(accent).font(.headline)
            }
            if !model.copyResults.isEmpty {
                copyResults
            }
            HStack {
                Button("返回选片") { model.step = .reviewing }.controlSize(.large)
                Spacer()
                if model.copying {
                    ProgressView().controlSize(.small)
                    Text("正在复制并校验内容…").foregroundStyle(.secondary)
                }
                Button("复制确定匹配的 RAW") { model.copy() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(model.plan.isEmpty || model.outputFolder == nil || model.copying)
            }
        }
        .padding(.vertical, 18)
        .disabled(model.copying)
    }

    private func summary(_ label: String, _ count: Int, _ icon: String, _ color: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.title2).foregroundStyle(color)
            VStack(alignment: .leading, spacing: 4) {
                Text(label).font(.caption).foregroundStyle(.secondary)
                Text("\(count)").font(.system(size: 24, weight: .semibold, design: .rounded))
            }
            Spacer()
        }
        .padding(12)
        .frame(maxWidth: .infinity)
        .background(panel, in: RoundedRectangle(cornerRadius: 9))
    }

    private var copyResults: some View {
        let success = model.copyResults.filter(\.succeeded).count
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("复制完成").font(.headline)
                Text("成功 \(success)").foregroundStyle(.green)
                Text("失败 / 跳过 \(model.copyResults.count - success)").foregroundStyle(.orange)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(model.copyResults) { result in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: result.succeeded ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                                .foregroundStyle(result.succeeded ? .green : .orange)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(result.source.name).font(.caption.monospaced())
                                Text(result.error ?? "已复制并校验内容一致")
                                    .font(.caption).foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                            }
                            Spacer()
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 48, maxHeight: 115)
        }
        .padding(10)
        .background(panel, in: RoundedRectangle(cornerRadius: 8))
    }
}
