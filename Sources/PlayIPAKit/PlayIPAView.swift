#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers
import UIKit

public struct PlayIPAView: View {
    @State private var items: [Item] = []
    @State private var picker = false
    @State private var busy = false
    @State private var message: String?
    @State private var output: Output?
    @State private var input = 0

    public init() {}
    private var library: Library {
        Library(root: URL.applicationSupportDirectory.appendingPathComponent("PlayIPAKit"))
    }
    public var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { picker = true } label: { Label("IPAを追加", systemImage: "plus.circle.fill") }
                    if items.contains(where: { $0.bundle == "example.prism" }) { Stepper("Prism 入力 W1   \(input)", value: $input, in: 0...255) }
                } footer: {
                    Text("ARM64 実験版 • SwiftUI、UIKit、Storyboard の一部に対応。未対応の命令や API で停止します。")
                }
                Section("ライブラリ  \(items.count)") {
                    if items.isEmpty { Text("「ファイル」から .ipa を選んでください").foregroundStyle(.secondary) }
                    ForEach(items) { item in
                        HStack(spacing: 14) {
                            Image(systemName: "cpu").font(.title).foregroundStyle(.indigo)
                            VStack(alignment: .leading) {
                                Text(item.name).font(.headline)
                                Text(item.bundle + " · " + item.version).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button {
                                let store = library, seed = UInt32(input)
                                perform {
                                    let frame = try await Task.detached(priority: .userInitiated) {
                                        try store.run(item, input: seed)
                                    }.value
                                    output = Output(id:UUID(),name: item.name, frame: frame)
                                }
                            } label: { Label("実行", systemImage: "play.fill") }
                            .buttonStyle(.borderedProminent)
                        }
                        .swipeActions {
                            Button("削除", role: .destructive) {
                                perform { try library.remove(item); items = try library.list() }
                            }
                        }
                    }
                }
            }
            .navigationTitle("PlayIPA")
            .disabled(busy)
            .overlay { if busy { ProgressView().padding().background(.regularMaterial, in: Capsule()) } }
        }
        .task { do { items = try library.list() } catch { message = error.localizedDescription } }
        .fileImporter(isPresented: $picker, allowedContentTypes: [UTType(filenameExtension: "ipa") ?? .data, .data]) { result in
            let store = library
            perform {
                let url = try result.get()
                items = try await Task.detached(priority: .userInitiated) {
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    _ = try store.add(url)
                    return try store.list()
                }.value
            }
        }
        .sheet(item: $output) { initial in
            let result = output ?? initial
            NavigationStack {
                VStack(spacing: 20) {
                    if let screen = result.frame.screen {
                        GuestDisplay(screen: screen) { button in
                            guard let session = result.frame.session else { return }
                            perform {
                                do {
                                    let frame = try await session.tap(button)
                                    if output?.id == result.id { output = Output(id:result.id,name:result.name,frame:frame) }
                                } catch {
                                    output = nil
                                    throw error
                                }
                            }
                        }
                        .id(screen.depth)
                        .transition(.opacity)
                        .disabled(busy)
                    } else if let image = result.image {
                        Image(uiImage: image).interpolation(.none).resizable().scaledToFit().frame(maxWidth: 480)
                    }
                    if result.frame.screen == nil { Text("戻り値  \(result.frame.value)").font(.title2.bold()) }
                    if result.frame.pendingTasks > 0, let session = result.frame.session {
                        Button("予約タスクをコンテナー内で実行（\(result.frame.pendingTasks)件）") {
                            perform {
                                let frame = try await session.runBackgroundTask()
                                if output?.id == result.id { output = Output(id:result.id,name:result.name,frame:frame) }
                            }
                        }.disabled(busy)
                    }
                    Text("\(result.frame.steps) ステップ").monospacedDigit()
                }.animation(.easeInOut(duration:0.22),value:result.frame.screen?.depth)
                .task(id:result.id) {
                    do {
                        while !Task.isCancelled, output?.id == result.id, output?.frame.timedWork == true {
                            try await Task.sleep(nanoseconds:100_000_000)
                            guard !busy, output?.id == result.id, let session = output?.frame.session else { continue }
                            if let frame = try await session.advanceIfDue(), output?.id == result.id, !Task.isCancelled {
                                output = Output(id:result.id,name:result.name,frame:frame)
                            }
                        }
                    } catch is CancellationError {
                        return
                    } catch {
                        if output?.id == result.id {
                            output = nil
                            message = error.localizedDescription
                        }
                    }
                }
                .padding().navigationTitle(result.name)
                    .toolbar { Button("閉じる") { output = nil } }
            }
        }
        .alert("PlayIPA", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") { message = nil }
        } message: { Text(message ?? "") }
    }

    @MainActor private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do { try await action() } catch { message = error.localizedDescription }
        }
    }
}

private struct Output: Identifiable {
    let id: UUID
    let name: String
    let frame: Frame
    var image: UIImage? {
        guard let source = CGDataProvider(data: frame.pixels as CFData),
              let cg = CGImage(width: 128, height: 128, bitsPerComponent: 8, bitsPerPixel: 32,
                               bytesPerRow: 512, space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                               provider: source, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { return nil }
        return UIImage(cgImage: cg)
    }
}
#endif
