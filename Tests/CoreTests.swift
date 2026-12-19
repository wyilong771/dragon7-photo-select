import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

struct TestFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

func expect(_ condition: @autoclosure () throws -> Bool, _ message: String) throws {
    if try !condition() { throw TestFailure(message: message) }
}

func write(_ name: String, in folder: URL, contents: String? = nil) throws -> URL {
    let url = folder.appendingPathComponent(name)
    try Data((contents ?? "synthetic data for \(name)").utf8).write(to: url)
    return url
}

func makeFolder(_ name: String, in root: URL) throws -> URL {
    let url = root.appendingPathComponent(name, isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
    return url
}

@main
struct CoreTests {
    @MainActor
    static func main() async throws {
        guard CommandLine.arguments.count == 1 else {
            throw TestFailure(message: "测试仅使用程序内生成的合成素材，无需提供路径。")
        }
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("Dragon7PhotoSelectTests-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: root) }

        try syntheticTests(root: root)
        try await modelTests(root: root)
        try jpegTests(root: root)
        try syntheticCopyTests(root: root)
        print("全部已执行测试通过。测试期间生成的文件已在退出时清理。")
    }

    static func syntheticTests(root: URL) throws {
        let fm = FileManager.default
        let jpgFolder = try makeFolder("jpg", in: root)
        let rawFolder = try makeFolder("raw", in: root)
        let out = try makeFolder("output", in: root)

        let jpgNames = ["A.JPG", "shoe.jpeg", "NoMatch.JPG", "Multi.jpg", "custom.JPG",
                        "Case.JPG", "same.JPG", "same.jpeg"]
        for name in jpgNames { _ = try write(name, in: jpgFolder) }
        let rawNames = ["a.NEF", "SHOE.cR3", "multi.NRW", "MULTI.ARW", "custom.xyzraw",
                        "case.DnG", "same.RAF", "NoMatch.txt"]
        for name in rawNames { _ = try write(name, in: rawFolder) }
        // These are deliberately synthetic bytes. Extension support is filename recognition.
        for ext in Matching.defaultExtensions {
            _ = try write("format-\(ext).JPG", in: jpgFolder)
            _ = try write("FORMAT-\(ext).\(ext.uppercased())", in: rawFolder)
        }
        _ = try makeFolder("directory.NEF", in: rawFolder)
        let nested = try makeFolder("nested", in: rawFolder)
        _ = try write("NoMatch.NEF", in: nested)
        try fm.createSymbolicLink(at: rawFolder.appendingPathComponent("NoMatch.NEF"),
                                  withDestinationURL: rawFolder.appendingPathComponent("a.NEF"))

        let extensions = try Matching.parseExtensions(Matching.defaultExtensions.joined(separator: ", ") + "；.XYzRAW")
        try expect(extensions.contains("xyzraw"), "自定义后缀解析错误")
        do {
            _ = try Matching.parseExtensions("NEF, JPG")
            throw TestFailure(message: "应拒绝把 JPG 作为 RAW 后缀")
        } catch ToolError.invalidExtensions {}
        let imported = try Matching.importPhotos(jpgFolder: jpgFolder, rawFolder: rawFolder,
                                                   rawExtensions: extensions)
        try expect(imported.jpgs.count == jpgNames.count + Matching.defaultExtensions.count, "分别导入的 JPG 数量错误")
        try expect(imported.raws.count == 7 + Matching.defaultExtensions.count, "RAW 导入数量错误")
        var selected = PhotoSelection(photos: imported.jpgs)
        let all = Matching.match(imported, selection: selected)
        try expect(all.first { $0.jpg.name == "NoMatch.JPG" }?.candidates.count == 0, "缺失匹配错误")
        try expect(all.first { $0.jpg.name == "Multi.jpg" }?.candidates.count == 2, "多候选数量错误")
        try expect(all.first { $0.jpg.name == "Multi.jpg" }?.resolved == nil, "多候选不应自动匹配")
        try expect(all.first { $0.jpg.name == "A.JPG" }?.resolved?.name == "a.NEF", "大小写匹配错误")
        try expect(all.first { $0.jpg.name == "shoe.jpeg" }?.resolved?.name == "SHOE.cR3", "不同后缀匹配错误")
        try expect(all.first { $0.jpg.name == "custom.JPG" }?.resolved?.name == "custom.xyzraw", "扩展后缀匹配错误")
        for ext in Matching.defaultExtensions {
            try expect(all.first { $0.jpg.name == "format-\(ext).JPG" }?.resolved?.name ==
                       "FORMAT-\(ext).\(ext.uppercased())", "默认后缀识别失败：\(ext)")
        }
        print("PASS 合成文件：分别导入、大小写、JPEG、缺失、多候选、目录/符号链接排除、24 个默认后缀与自定义后缀")

        try expect(selected.count == imported.jpgs.count, "默认全选错误")
        selected.clear()
        for photo in imported.jpgs where ["A.JPG", "Multi.jpg", "NoMatch.JPG", "same.JPG", "same.jpeg"].contains(photo.name) {
            selected.toggle(photo)
        }
        try expect(selected.count == 5, "独立选片错误")
        let a = imported.jpgs.first { $0.name == "A.JPG" }!
        selected.toggle(a)
        try expect(selected.count == 4 && !selected.contains(a), "独立取消错误")
        selected.toggle(a)
        var matches = Matching.match(imported, selection: selected)
        try expect(matches.count == 5, "仅保留 JPG 参与匹配错误")
        try expect(Matching.copyPlan(matches).count == 2, "未确认多候选不应复制，重复 RAW 应去重")
        let multiIndex = matches.firstIndex { $0.jpg.name == "Multi.jpg" }!
        matches[multiIndex].manualChoice = matches[multiIndex].candidates.first { $0.name == "MULTI.ARW" }!.id
        matches = Matching.match(imported, selection: selected, previous: matches)
        let plan = Matching.copyPlan(matches)
        try expect(Set(plan.map(\.name)) == ["a.NEF", "MULTI.ARW", "same.RAF"], "人工选择或去重错误")
        let sentinel = try write("a.NEF", in: out, contents: "preexisting")
        let sentinelDigest = try SafeCopy.digest(sentinel)
        let copied = SafeCopy.copy(plan, to: out)
        try expect(copied.filter(\.succeeded).count == 2, "部分成功/失败统计错误")
        try expect(copied.first { $0.source.name == "a.NEF" }?.error != nil, "同名冲突未报告")
        try expect(try SafeCopy.digest(sentinel) == sentinelDigest, "既有目标被修改")
        for result in copied where result.succeeded {
            try expect(try SafeCopy.digest(result.source.url) == SafeCopy.digest(result.destination), "复制字节不一致")
        }
        try expect(Set(try fm.contentsOfDirectory(atPath: out.path)) == ["a.NEF", "MULTI.ARW", "same.RAF"], "输出含未选文件或残留文件")
        let repeatResults = SafeCopy.copy(plan, to: out)
        try expect(repeatResults.allSatisfy { !$0.succeeded }, "重复复制应全部跳过")
        let copyIntoSource = SafeCopy.copy(plan, to: rawFolder)
        try expect(copyIntoSource.allSatisfy { !$0.succeeded }, "选择 RAW 源目录时不可覆盖")
        let disappeared = Photo(url: rawFolder.appendingPathComponent("missing.NEF"))
        try expect(SafeCopy.copy([disappeared], to: out).first?.succeeded == false, "源文件缺失未报告")
        let invalidOutput = out.appendingPathComponent("nonexistent")
        try expect(SafeCopy.copy(plan, to: invalidOutput).allSatisfy { !$0.succeeded }, "目标目录无效未报告")
        print("PASS 合成文件：保留/取消、仅匹配子集、手工确认、去重、同名冲突、不覆盖源、重复复制、错误报告、字节校验")

        let sameFolder = try makeFolder("same-folder", in: root)
        _ = try write("single.jpg", in: sameFolder)
        _ = try write("SiNgLe.OrF", in: sameFolder)
        let same = try Matching.importPhotos(jpgFolder: sameFolder, rawFolder: sameFolder, rawExtensions: extensions)
        let result = Matching.match(same, selection: PhotoSelection(photos: same.jpgs))
        try expect(result.count == 1 && result[0].resolved?.name == "SiNgLe.OrF", "同目录匹配错误")
        print("PASS 合成文件：同一文件夹导入和匹配")
    }

    @MainActor
    static func modelTests(root: URL) async throws {
        let model = SelectionModel()
        model.separateFolders = true
        model.jpgFolder = root.appendingPathComponent("jpg", isDirectory: true)
        model.rawFolder = root.appendingPathComponent("raw", isDirectory: true)
        try expect(model.importReady, "应用导入按钮的启用状态错误")
        model.load()
        try expect(model.step == .reviewing && model.error == nil, "应用导入阶段失败")
        try expect(model.selection.count == model.imported.jpgs.count && model.currentIndex == 0,
                   "应用选片初始状态错误")
        model.move(1)
        try expect(model.currentIndex == 1, "下一张预览错误")
        model.move(-1)
        try expect(model.currentIndex == 0, "上一张预览错误")
        model.clearSelection()
        for photo in model.imported.jpgs where ["A.JPG", "Multi.jpg", "NoMatch.JPG"].contains(photo.name) {
            model.toggle(photo)
        }
        try expect(model.selection.count == 3, "应用保留数量错误")
        model.matchSelected()
        try expect(model.step == .matching && model.matches.count == 3 && model.plan.count == 1,
                   "应用匹配阶段或复制计划错误")
        let multi = model.matches.first { $0.jpg.name == "Multi.jpg" }!
        let candidate = multi.candidates.first { $0.name == "MULTI.ARW" }!
        model.chooseCandidate(matchID: multi.id, candidate: candidate.id)
        try expect(model.plan.count == 2, "人工确认没有更新复制计划")
        model.chooseCandidate(matchID: multi.id, candidate: nil)
        try expect(model.plan.count == 1, "取消人工确认没有更新复制计划")
        model.chooseCandidate(matchID: multi.id, candidate: candidate.id)
        let output = try makeFolder("model-output", in: root)
        model.outputFolder = output
        model.copy()
        for _ in 0..<100 where model.copying {
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        try expect(!model.copying && model.copyResults.count == 2 &&
                   model.copyResults.allSatisfy(\.succeeded), "应用复制流程或结果显示数据错误")
        try expect(Set(try FileManager.default.contentsOfDirectory(atPath: output.path)) ==
                   ["a.NEF", "MULTI.ARW"], "应用复制了未确认文件")
        print("PASS 应用状态：导入 → 复核逐张查看和保留 → 匹配 → 人工确认/取消 → 异步复制与结果统计")
    }

    // All image and RAW-like fixtures are produced in the temporary test directory.
    // No camera images or externally supplied fixture directories are accepted.
    static func makeJPEG(_ name: String, in folder: URL, orientation: Int = 1) throws -> URL {
        let url = folder.appendingPathComponent(name)
        guard let context = CGContext(data: nil, width: 960, height: 640,
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw TestFailure(message: "无法生成测试图像")
        }
        context.setFillColor(red: 0.12, green: 0.23, blue: 0.39, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 960, height: 640))
        context.setFillColor(red: 0.34, green: 0.76, blue: 0.85, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 480, height: 640))
        context.setFillColor(red: 0.96, green: 0.69, blue: 0.24, alpha: 1)
        context.fill(CGRect(x: 580, y: 60, width: 280, height: 180))
        guard let image = context.makeImage(),
              let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw TestFailure(message: "无法创建测试 JPEG") }
        let properties: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: 0.85,
            kCGImagePropertyOrientation: orientation
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        try expect(CGImageDestinationFinalize(destination), "测试 JPEG 编码失败")
        return url
    }

    static func jpegTests(root: URL) throws {
        let folder = try makeFolder("jpeg-preview", in: root)
        let landscape = try makeJPEG("landscape.JPG", in: folder)
        let rotated = try makeJPEG("rotated.jpeg", in: folder, orientation: 6)
        let broken = try write("invalid.JPG", in: folder, contents: "not a JPEG")
        guard let thumbnail = jpegPreview(landscape, maxPixelSize: 360),
              let preview = jpegPreview(landscape, maxPixelSize: 2000),
              let portrait = jpegPreview(rotated, maxPixelSize: 360)
        else { throw TestFailure(message: "合成 JPEG 预览失败") }
        try expect(thumbnail.width == 360 && thumbnail.height == 240, "缩略图尺寸不符合预期")
        try expect(preview.width == 960 && preview.height == 640, "大图尺寸不符合预期")
        try expect(portrait.width == 240 && portrait.height == 360, "EXIF 方向变换失败")
        try expect(jpegPreview(broken, maxPixelSize: 360) == nil, "损坏的 JPEG 应报告不可读取")
        print("PASS 预览：生成有效 JPEG、缩略图和大图尺寸、EXIF 方向、损坏 JPEG")
    }

    static func syntheticCopyTests(root: URL) throws {
        let fm = FileManager.default
        let folder = try makeFolder("synthetic-pairs", in: root)
        let output = try makeFolder("synthetic-copy", in: root)
        for index in 1...5 {
            _ = try makeJPEG(String(format: "image_%03d.JPG", index), in: folder)
            let name = String(format: "image_%03d.NEF", index)
            let bytes = Data((0..<(2 * 1024 * 1024 + index)).map { UInt8(truncatingIfNeeded: $0 + index) })
            try bytes.write(to: folder.appendingPathComponent(name))
        }
        let imported = try Matching.importPhotos(jpgFolder: folder, rawFolder: folder,
                                                  rawExtensions: Set(Matching.defaultExtensions))
        try expect(imported.jpgs.count == 5 && imported.raws.count == 5, "合成五对导入错误")
        let inputs = imported.jpgs + imported.raws
        let digests = try Dictionary(uniqueKeysWithValues: inputs.map { ($0.id, try SafeCopy.digest($0.url)) })
        var selection = PhotoSelection(photos: imported.jpgs)
        let all = Matching.match(imported, selection: selection)
        try expect(all.count == 5 && all.allSatisfy { $0.candidates.count == 1 }, "合成五对匹配错误")
        for photo in imported.jpgs where ["image_002", "image_004"].contains(photo.stem) {
            selection.toggle(photo)
        }
        let plan = Matching.copyPlan(Matching.match(imported, selection: selection))
        let expected = Set(["image_001.NEF", "image_003.NEF", "image_005.NEF"])
        try expect(selection.count == 3 && Set(plan.map(\.name)) == expected, "选片复制计划错误")
        let results = SafeCopy.copy(plan, to: output)
        try expect(results.count == 3 && results.allSatisfy(\.succeeded), "合成 RAW 复制错误")
        try expect(Set(try fm.contentsOfDirectory(atPath: output.path)) == expected, "复制后目录含多余文件")
        for result in results {
            try expect(try SafeCopy.digest(result.destination) == digests[result.source.id], "副本 SHA-256 不一致")
        }
        try expect(SafeCopy.copy(plan, to: output).allSatisfy { !$0.succeeded }, "重复复制应被拒绝")
        for result in results {
            try expect(try SafeCopy.digest(result.destination) == digests[result.source.id], "现有副本被修改")
        }
        for photo in inputs {
            try expect(try SafeCopy.digest(photo.url) == digests[photo.id], "合成源文件被修改")
        }
        print("PASS 合成五对：5/5 唯一匹配、保留 3 张、复制 3 个多 MB 文件、SHA-256 一致、重复拒绝、10 个源文件内容不变")
    }
}
