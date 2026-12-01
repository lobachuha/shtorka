import SwiftUI
import AppKit
import Vision
import UniformTypeIdentifiers

struct Mask: Identifiable {
    let id = UUID()
    var rect: CGRect
    var label: String? = nil
}
struct Suggestion: Identifiable {
    let id = UUID()
    let rect: CGRect
    let key: String
    let kind: String
}

@MainActor final class Editor: ObservableObject {
    @Published var image: NSImage?
    @Published var masks: [Mask] = []
    @Published var suggestions: [Suggestion] = []
    @Published var status = "Перетащите изображение или откройте файл"
    private var generation = UUID()
    private var history: [([Mask], [Suggestion])] = []
    private var labels: [String: String] = [:]
    private func snapshot() { history.append((masks, suggestions)) }

    func open(_ url: URL) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 50000] as CFDictionary) else {
            status = "Не удалось открыть изображение"; return
        }
        image = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        masks = []; suggestions = []; history = []; labels = [:]; generation = UUID()
        let token = generation
        status = "Распознавание текста…"
        DispatchQueue.global(qos: .userInitiated).async {
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = false
            do {
                try VNImageRequestHandler(cgImage: cg).perform([request])
                let detector = try NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue | NSTextCheckingResult.CheckingType.phoneNumber.rawValue)
                var found: [Suggestion] = []
                for observation in request.results ?? [] {
                    guard let text = observation.topCandidates(1).first else { continue }
                    let string = text.string
                    for match in detector.matches(in: string, range: NSRange(string.startIndex..., in: string)) {
                        guard let range = Range(match.range, in: string) else { continue }
                        let value = String(string[range])
                        let isEmail = match.resultType == .link && value.contains("@")
                        guard isEmail || match.resultType == .phoneNumber else { continue }
                        let box = (try? text.boundingBox(for: range))?.boundingBox ?? observation.boundingBox
                        let rect = CGRect(x: box.minX * CGFloat(cg.width), y: (1 - box.maxY) * CGFloat(cg.height), width: box.width * CGFloat(cg.width), height: box.height * CGFloat(cg.height)).insetBy(dx: -3, dy: -3).integral.intersection(CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
                        let key = isEmail ? value.lowercased() : value.filter(\.isNumber)
                        found.append(Suggestion(rect: rect, key: key, kind: isEmail ? "Клиент" : "Телефон"))
                    }
                }
                let result = found.sorted { $0.rect.minY < $1.rect.minY }
                DispatchQueue.main.async {
                    guard self.generation == token else { return }
                    self.suggestions = result
                    var counts: [String: Int] = [:]
                    for item in result {
                        let key = item.kind + ":" + item.key
                        guard self.labels[key] == nil else { continue }
                        let index = counts[item.kind, default: 0]
                        counts[item.kind] = index + 1
                        self.labels[key] = "\(item.kind) \(String(UnicodeScalar(65 + index % 26)!))\(index >= 26 ? String(index / 26 + 1) : "")"
                    }
                    self.status = result.isEmpty ? "Совпадений не найдено. Выделите область вручную." : "Найдено совпадений: \(result.count)"
                }
            } catch {
                DispatchQueue.main.async { if self.generation == token { self.status = "Распознавание недоступно. Выделите область вручную." } }
            }
        }
    }
    func add(_ mask: Mask) { snapshot(); masks.append(mask) }
    func remove(_ mask: Mask) { snapshot(); masks.removeAll { $0.id == mask.id } }
    func undo() { guard let previous = history.popLast() else { return }; masks = previous.0; suggestions = previous.1 }
    func apply(_ suggestion: Suggestion, labeled: Bool) {
        let group = suggestions.filter { $0.kind == suggestion.kind && $0.key == suggestion.key }
        let keys = Array(NSOrderedSet(array: suggestions.filter { $0.kind == suggestion.kind }.map(\.key))) as? [String] ?? []
        let index = keys.firstIndex(of: suggestion.key) ?? 0
        let labelKey = suggestion.kind + ":" + suggestion.key
        let assigned = labels.values.filter { $0.hasPrefix(suggestion.kind + " ") }.count
        let labelIndex = max(index, assigned)
        let label = labels[labelKey] ?? "\(suggestion.kind) \(String(UnicodeScalar(65 + labelIndex % 26)!))\(labelIndex >= 26 ? String(labelIndex / 26 + 1) : "")"
        labels[labelKey] = label
        snapshot()
        masks.append(contentsOf: group.map { Mask(rect: $0.rect, label: labeled ? label : nil) })
        suggestions.removeAll { $0.kind == suggestion.kind && $0.key == suggestion.key }
    }
    func renderedImage() -> CGImage? {
        guard let image, let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let context = CGContext(data: nil, width: cg.width, height: cg.height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        for mask in masks {
            let rect = CGRect(x: mask.rect.minX, y: CGFloat(cg.height) - mask.rect.maxY, width: mask.rect.width, height: mask.rect.height).integral
            context.setFillColor(NSColor.black.cgColor); context.fill(rect)
            if let label = mask.label {
                let font = NSFont.systemFont(ofSize: max(8, min(18, rect.height * 0.65)))
                let attributed = NSAttributedString(string: label, attributes: [.font: font, .foregroundColor: NSColor.white])
                let line = CTLineCreateWithAttributedString(attributed)
                let bounds = CTLineGetBoundsWithOptions(line, [])
                if bounds.width + 4 <= rect.width && bounds.height + 2 <= rect.height {
                    context.textPosition = CGPoint(x: rect.minX + 2, y: rect.midY - bounds.midY)
                    CTLineDraw(line, context)
                }
            }
        }
        return context.makeImage()
    }
    func copy() {
        guard !masks.isEmpty, let result = renderedImage() else { status = "Не удалось обработать изображение"; return }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dest, result, nil)
        guard CGImageDestinationFinalize(dest) else { return }
        NSPasteboard.general.clearContents()
        if NSPasteboard.general.setData(data as Data, forType: .png) { status = "Изображение скопировано" }
    }
}

struct ContentView: View {
    @StateObject private var editor = Editor()
    @State private var importing = false
    @State private var start: CGPoint?
    @State private var current: CGPoint?
    @State private var zoom: CGFloat = 1
    var body: some View {
        VStack {
            HStack {
                Button("Открыть") { importing = true }.keyboardShortcut("o")
                Button("Отменить") { editor.undo() }.keyboardShortcut("z")
                Button("−") { zoom = max(1, zoom / 1.25) }
                Button("+") { zoom = min(4, zoom * 1.25) }
                Spacer()
                Button("Копировать PNG") { editor.copy() }.disabled(editor.masks.isEmpty)
            }.padding()
            Text(editor.status).foregroundStyle(.secondary)
            if let image = editor.image {
                ScrollView([.horizontal, .vertical]) { GeometryReader { geo in
                    let scale = min(geo.size.width / image.size.width, geo.size.height / image.size.height) * zoom
                    let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
                    ZStack(alignment: .topLeading) {
                        Image(nsImage: editor.renderedImage().map { NSImage(cgImage: $0, size: image.size) } ?? image).resizable().frame(width: size.width, height: size.height)
                        ForEach(editor.masks) { mask in
                            Color.clear.frame(width: mask.rect.width * scale, height: mask.rect.height * scale)
                                .contentShape(Rectangle())
                                .position(x: mask.rect.midX * scale, y: mask.rect.midY * scale)
                                .contextMenu { Button("Удалить маску") { editor.remove(mask) } }
                        }
                        ForEach(editor.suggestions) { item in
                            Rectangle().stroke(.orange, lineWidth: 2).background(.orange.opacity(0.15))
                                .frame(width: item.rect.width * scale, height: item.rect.height * scale)
                                .position(x: item.rect.midX * scale, y: item.rect.midY * scale)
                                .contextMenu { Button("Закрыть все совпадения") { editor.apply(item, labeled: false) }; Button("Заменить подписью") { editor.apply(item, labeled: true) } }
                        }
                        if let start, let current {
                            Rectangle().fill(.black.opacity(0.6)).frame(width: abs(current.x-start.x), height: abs(current.y-start.y)).position(x: (current.x+start.x)/2, y: (current.y+start.y)/2)
                        }
                    }.frame(width: size.width, height: size.height).contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 2).onChanged { value in start = value.startLocation; current = value.location }.onEnded { value in
                            let rect = CGRect(x: min(value.startLocation.x, value.location.x)/scale, y: min(value.startLocation.y, value.location.y)/scale, width: abs(value.location.x-value.startLocation.x)/scale, height: abs(value.location.y-value.startLocation.y)/scale).intersection(CGRect(origin: .zero, size: image.size)).integral
                            if rect.width > 1 && rect.height > 1 { editor.add(Mask(rect: rect)) }; start = nil; current = nil
                        })
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }.frame(minWidth: 680 * zoom, minHeight: 400 * zoom) }.padding()
                Text("Выделите область мышью. Для подсказки используйте правую кнопку мыши.").font(.caption).foregroundStyle(.secondary)
            } else { Spacer(); Image(systemName: "photo.badge.plus").font(.system(size: 60)).foregroundStyle(.secondary); Spacer() }
        }.frame(minWidth: 720, minHeight: 500)
            .fileImporter(isPresented: $importing, allowedContentTypes: [.png, .jpeg]) { result in if case .success(let url) = result { let access = url.startAccessingSecurityScopedResource(); defer { if access { url.stopAccessingSecurityScopedResource() } }; editor.open(url) } }
            .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                guard let provider = providers.first else { return false }
                _ = provider.loadObject(ofClass: URL.self) { url, _ in if let url { DispatchQueue.main.async { editor.open(url) } } }; return true
            }
    }
}
@main struct ShtorkaApp: App { var body: some Scene { WindowGroup { ContentView() } } }
