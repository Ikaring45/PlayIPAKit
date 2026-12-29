#if os(iOS)
import SwiftUI
import WebKit

struct GuestVideoPanel:View {
    let home:GuestHomeContent
    let session:GuestSession
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var request:Request?
    @State private var loading = false
    @State private var document:String?
    @State private var errorText:String?
    @FocusState private var focused:Bool
    private struct Request:Identifiable {
        let id = UUID()
        let query:String
    }

    var body:some View {
        NavigationStack {
            VStack(spacing:12) {
                HStack {
                    HStack {
                        Image(systemName:"magnifyingglass").foregroundStyle(.secondary)
                        TextField(home.searchPrompt,text:$text).focused($focused)
                            .autocorrectionDisabled().submitLabel(.search)
                            .onSubmit { search() }
                        if !text.isEmpty {
                            Button { text = "" } label: {
                                Image(systemName:"xmark.circle.fill").foregroundStyle(.secondary)
                            }.accessibilityLabel("入力を消去")
                        }
                    }
                    .padding(10).background(.quaternary,in:RoundedRectangle(cornerRadius:14))
                    Button("検索") { search() }
                        .disabled(loading || text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
                }.padding(.horizontal)
                if loading {
                    Spacer()
                    ProgressView("動画を取得中")
                    Spacer()
                } else if let errorText {
                    Spacer()
                    Text(errorText).font(.callout).multilineTextAlignment(.center).padding()
                    Spacer()
                } else if let document {
                    VideoDocument(html:document).padding(.horizontal,8)
                } else {
                    Spacer()
                    VStack(spacing:12) {
                        Text("ホームから受信した案内").font(.caption).foregroundStyle(.secondary)
                        Text(home.heading).font(.title3.bold())
                        Text(home.message).foregroundStyle(.secondary)
                    }
                    .multilineTextAlignment(.center).padding()
                    Spacer()
                }
                Text("互換表示  ·  検索語は www.youtube.com に送信します。画像は i.ytimg.com から取得します。")
                    .font(.caption).foregroundStyle(.secondary).padding(.horizontal)
            }
            .navigationTitle("動画一覧")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("戻る") { dismiss() } }
            .task(id:request?.id) {
                guard let current = request else { return }
                do {
                    let page = try await session.searchVideos(current.query)
                    guard !Task.isCancelled, current.id == request?.id else { return }
                    document = page.document()
                } catch {
                    guard !Task.isCancelled, current.id == request?.id else { return }
                    errorText = error.localizedDescription
                }
                loading = false
            }
        }
    }

    private func search() {
        guard !loading, !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { return }
        focused = false
        loading = true
        errorText = nil
        document = nil
        request = Request(query:text.trimmingCharacters(in:.whitespacesAndNewlines))
    }
}

private struct VideoDocument:UIViewRepresentable {
    let html:String
    func makeUIView(context:Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame:.zero,configuration:configuration)
        view.isOpaque = false
        view.loadHTMLString(html,baseURL:nil)
        return view
    }
    func updateUIView(_ view:WKWebView,context:Context) {}
}
#endif
