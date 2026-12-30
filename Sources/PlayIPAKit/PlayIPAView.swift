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
                            interact(result) { try await $0.tap(button) }
                        }
                        .id(screen.depth)
                        .transition(.opacity)
                        .disabled(busy || result.frame.waitingForMain || result.frame.stoppedReason != nil)
                    } else if let image = result.image {
                        Image(uiImage: image).interpolation(.none).resizable().scaledToFit().frame(maxWidth: 480)
                    }
                    if result.frame.screen == nil { Text("戻り値  \(result.frame.value)").font(.title2.bold()) }
                    if result.frame.pendingTasks > 0, result.frame.session != nil {
                        Button("予約タスクをコンテナー内で実行（\(result.frame.pendingTasks)件）") {
                            interact(result,stopOnFailure:false) { try await $0.runBackgroundTask() }
                        }.disabled(busy)
                    }
                    if let value = result.frame.editorText, result.frame.session != nil {
                        let field = result.frame.editorID
                        GuestKeyboard(value:value) { change, submit in
                            interact(result) { try await $0.edit(field,change,submit:submit) }
                        }
                        .id(field)
                        .disabled(busy)
                    }
                    if let reason = result.frame.stoppedReason {
                        DisclosureGroup("実行停止・最後に描画した画面を表示中") {
                            ScrollView { Text(reason).font(.caption).textSelection(.enabled) }
                                .frame(maxHeight:110)
                        }.font(.footnote)
                    }
                    Text("\(result.frame.steps) ステップ").monospacedDigit()
                }.animation(.easeInOut(duration:0.22),value:result.frame.screen?.depth)
                .task(id:busy ? nil : result.refreshID) { await refresh(result) }
                .padding().navigationTitle(result.name)
                    .toolbar { Button("閉じる") { output = nil } }
            }
        }
        .alert("PlayIPA", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK") { message = nil }
        } message: { Text(message ?? "") }
    }

    // A tap or edit can schedule work after the previous frame went idle.
    // A new frame restarts polling without changing the sheet's identity.
    @MainActor private func refresh(_ source:Output) async {
        guard let revision = source.refreshID, let session = source.frame.session else { return }
        do {
            while !Task.isCancelled, !busy, output?.revision == revision {
                try await Task.sleep(nanoseconds:100_000_000)
                guard !busy, !Task.isCancelled, output?.revision == revision else { return }
                guard let frame = try await session.advanceIfDue() else { continue }
                guard !busy, !Task.isCancelled, output?.revision == revision else { return }
                output = source.updated(frame)
                return
            }
        } catch is CancellationError {
            return
        } catch {
            guard !busy, !Task.isCancelled, output?.revision == revision else { return }
            output = source.stopped(after:error)
        }
    }

    @MainActor private func interact(_ source:Output,stopOnFailure:Bool = true,
                                    _ operation:@escaping @MainActor (GuestSession) async throws -> Frame) {
        guard let session = source.frame.session, output?.revision == source.revision else { return }
        perform {
            guard output?.revision == source.revision else { return }
            do {
                let frame = try await operation(session)
                if output?.revision == source.revision { output = source.updated(frame) }
            } catch is CancellationError {
                return
            } catch {
                guard output?.revision == source.revision else { return }
                if stopOnFailure { output = source.stopped(after:error) }
                else { message = error.localizedDescription }
            }
        }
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

// A system keyboard for the active non-secure guest first responder.
// Editing and Return are delivered through the guest's delegate and targets.
private struct GuestKeyboard: View {
    let value:String
    let send:(GuestTextEdit,Bool) -> Void
    @State private var draft:String?
    @FocusState private var focused:Bool

    init(value:String,send:@escaping (GuestTextEdit,Bool) -> Void) {
        self.value = value
        self.send = send
    }

    private func submit() {
        guard (draft ?? value).utf16.count <= 8192 else { return }
        if let draft { send(.replace(draft),true) }
        else { send(.submit,false) }
    }
    var body:some View {
        HStack {
            TextField("アプリに入力",text:Binding(get:{ draft ?? value },set:{ draft = $0 == value ? nil : $0 }))
                .textFieldStyle(.roundedBorder)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focused)
                .onSubmit { submit() }
            Button("確定") { submit() }
                .disabled((draft ?? value).utf16.count > 8192)
            Button { send(.resign,false) } label: {
                Image(systemName:"keyboard.chevron.compact.down")
            }.accessibilityLabel("入力を終了")
        }
        .onAppear { focused = true }
        // Ignore unrelated guest refreshes while the host draft is unsent.
        .onChange(of:value) { updated in if draft == updated { draft = nil } }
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
                        Text("ホームの受信には「POSTも許可」が必要です。画面にはIPA自身が生成した内容だけを表示します。")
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
    let revision = UUID()
    let name: String
    let frame: Frame
    var refreshID:UUID? { frame.timedWork && frame.session != nil ? revision : nil }
    func updated(_ frame:Frame) -> Output {
        Output(id:id,name:name,frame:frame)
    }
    func stopped(after error:Error) -> Output {
        updated(frame.frozen(after:error.localizedDescription))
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
