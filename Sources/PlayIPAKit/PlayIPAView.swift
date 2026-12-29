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
    @State private var showingVideos = false
    @State private var input = 0
    @State private var networkItem:Item?
    @State private var approvedLaunch:(Item,Set<String>,Bool)?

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
                Section {
                    if items.isEmpty { Text("「ファイル」から .ipa を選んでください").foregroundStyle(.secondary) }
                    ForEach(items) { item in
                        HStack(spacing: 14) {
                            Image(systemName: "cpu").font(.title).foregroundStyle(.indigo)
                            VStack(alignment: .leading) {
                                Text(item.name).font(.headline)
                                Text(item.bundle + " · " + item.version).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button { networkItem = item } label: {
                                Image(systemName:"network").frame(minWidth:32,minHeight:44)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("通信先を指定して実行")
                            Button { launch(item,hosts:[]) } label: { Label("実行", systemImage: "play.fill") }
                            .buttonStyle(.borderedProminent)
                        }
                        .swipeActions {
                            Button("削除", role: .destructive) {
                                perform { try library.remove(item); items = try library.list() }
                            }
                        }
                    }
                } header: {
                    Text("ライブラリ  \(items.count)")
                } footer: {
                    Text("通常はオフラインです。地球儀ボタンで、今回の実行だけ通信先を許可できます。")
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
        .sheet(item:$networkItem,onDismiss:{
            if let (item,hosts,post) = approvedLaunch {
                approvedLaunch = nil
                launch(item,hosts:hosts,allowPOST:post)
            }
        }) { item in
            NetworkGrant(item:item) { hosts,post in
                approvedLaunch = (item,hosts,post)
                networkItem = nil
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
                                    if let current = output, current.id == result.id {
                                        output = current.stopped(after:error)
                                    }
                                }
                            }
                        }
                        .id(screen.depth)
                        .transition(.opacity)
                        .disabled(busy || result.frame.stoppedReason != nil)
                    } else if let image = result.image {
                        Image(uiImage: image).interpolation(.none).resizable().scaledToFit().frame(maxWidth: 480)
                    }
                    if let home = result.frame.videoHome, let session = result.frame.session {
                        Button { showingVideos = true } label: {
                            Label("動画一覧を検索",systemImage:"magnifyingglass")
                        }
                        .buttonStyle(.borderedProminent)
                        .sheet(isPresented:$showingVideos) {
                            GuestVideoPanel(home:home,session:session)
                        }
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
                    if let reason = result.frame.stoppedReason {
                        DisclosureGroup("実行停止・最後に描画した画面を表示中") {
                            ScrollView { Text(reason).font(.caption).textSelection(.enabled) }
                                .frame(maxHeight:110)
                        }.font(.footnote)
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
                        if let current = output, current.id == result.id {
                            output = current.stopped(after:error)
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

    @MainActor private func launch(_ item:Item,hosts:Set<String>,allowPOST:Bool = false) {
        let store = library, seed = UInt32(input)
        perform {
            let frame = try await Task.detached(priority:.userInitiated) {
                try store.run(item,input:seed,allowedHosts:hosts,allowPOST:allowPOST)
            }.value
            output = Output(id:UUID(),name:item.name,frame:frame)
        }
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

private struct NetworkGrant: View {
    let item:Item
    let approve:(Set<String>,Bool) -> Void
    @State private var allowPOST = false
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""
    private var names:Set<String> {
        Set(input.split { $0.isWhitespace || $0 == "," || $0 == "、" }.map { $0.lowercased() })
    }
    private var valid:Bool {
        (1...12).contains(names.count) && names.allSatisfy(GuestHTTPTransport.validHost)
    }
    var body:some View {
        NavigationStack {
            Form {
                Section("今回だけ通信を許可") {
                    Text(item.name).font(.headline)
                    Text(item.bundle).foregroundStyle(.secondary)
                }
                Section {
                    if item.bundle == "com.google.ios.youtube" {
                        Button("YouTubeの通信先を入力") {
                            input = "www.youtube.com, youtubei.googleapis.com, i.ytimg.com"
                        }
                        Text("ホームの受信には「POSTも許可」が必要です。検索の案内が届くと、実行画面から公開動画を検索できます。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    TextField("example.com",text:$input,axis:.vertical)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .keyboardType(.URL).lineLimit(2...6)
                    if !input.isEmpty && !valid {
                        Text("ホスト名を確認してください。URL、IPアドレス、ポート、ワイルドカードは使えません。")
                            .foregroundStyle(.red)
                    }
                } header: {
                    Text("許可するホスト名")
                } footer: {
                    Text("信頼する公開サイトのホスト名をカンマ区切りで最大12件入力してください。サブドメインは個別に指定します。")
                }
                Section {
                    Toggle("POSTも許可", isOn:$allowPOST)
                    Text(allowPOST ? "このIPAは指定先に本文を送信できます。個人情報を含む場合や、サーバー上のデータを変更する場合があります。信頼できるIPAと宛先に限ってください。" : "GETとHEADのみ許可します。URLや一部のヘッダーが送信されます。")
                    Text("HTTPは暗号化されず、iOSで拒否される場合があります。")
                    Button("許可して実行") { approve(names,allowPOST) }.disabled(!valid)
                }
            }
            .navigationTitle("外部通信")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement:.cancellationAction) { Button("キャンセル") { dismiss() } } }
        }
    }
}

private struct Output: Identifiable {
    let id: UUID
    let name: String
    let frame: Frame
    func stopped(after error:Error) -> Output {
        Output(id:id,name:name,frame:frame.frozen(after:error.localizedDescription))
    }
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
