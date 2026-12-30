# PlayIPAKit 0.31 開発版

Swift Playgrounds で IPA を追加し、保存したコピーから ARM64 命令を解釈して、対応するアプリの画面を表示します。ボタンを押すとゲスト側の処理を実行します。外部ランチャーやゲスト専用の SDK は不要です。汎用の iOS 実行環境としては開発途中です。

## モーダル画面の検証ブランチ guest-presentation-0.31

表示中の子ビューコントローラから提示された画面を、ウィンドウの最前面で扱います。表示や終了の完了ブロックは、ゲストの画面遷移後に呼び出します。フォント属性の取得、べき乗の計算、読み込み表示の開始・停止と表示状態の管理を追加しました。インジケータの回転描画は未対応です。

### YouTube 21.51.1 の検索を確認する

Windows の ARM64 インタープリターで未変更の IPA を実行しました。動作を確認した範囲は次の通りです。

1. 「Use YouTube signed out」を押し、ホームの検索欄、案内文、下部の 4 つのアイコンを表示しました。
2. 検索欄をタップし「SwiftUI tutorial」を入力して確定しました。検索画面、入力文字、確定後の読み込み表示をゲストの描画出力で確認しました。
3. アプリ自身が検索の POST を送信しました。1 回の試行で HTTP 200、1,902,834 バイトの応答を受け取り、サムネイル URL から 20 種類の動画 ID を確認しました。この数は受信内容を調べた結果です。
4. アプリ内の `YTSearchResultsViewController.loadWithResponse:` と `YTSearchResponseViewController.loadWithModel:` に同じ応答が渡り、フィルター 5 項目と `YTIItemSectionRenderer` の処理に進みました。

メインキューの待機を分割した後の試行では、検索 POST の応答が HTTP 200、1,914,052 バイトでした。待機中に 135 回、直前の画面を保持してホストへ制御を戻しました。累計 277,448,113 命令で画面を取得できました。その後 277,572,924 命令で停止した SBCS 命令を含め、キャリー付き加減算に対応しました。

ゲスト画面で確認できたのは読み込み表示までです。検索結果の動画一覧、iPad 実機での動作は未確認です。以前の試行では、ホームに戻る途中に C++ のストリーム初期化でスタック範囲外の書き込みが発生し、停止することもありました。

### メインキューの待機

表示中のメインキューの最上位ブロックが `dispatch_group_wait` で待つ間、ワーカーを画面更新ごとに実行できます。待機中は直前の描画を保持し、操作を一時停止します。グループの完了または期限切れの後に元の復帰位置から続行します。入れ子のコールバックはこの中断の対象外です。命令数は累計で記録し、1 回の更新の上限と待機ごとの試行回数の上限を維持します。

### 対応機能

検索応答の処理中に停止していた `NSData` から Swift の `Data` への変換と、逆方向の変換を追加しました。[Swift Foundation の Data 定義](https://github.com/swiftlang/swift-foundation/blob/swift-6.0-RELEASE/Sources/FoundationEssentials/Data/Data.swift) を参照し、ゲストの空データ、14 バイトまでのインラインデータ、ゲストのヒープを使うスライスに対応しています。変換時点のバイト列を保存し、元の `NSMutableData` の書き換えから切り離します。大容量スライスや、別の実装が生成した格納領域からの逆変換には対応していません。

libc++ の `call_once` は初期化関数が正常に返った時点で完了を記録します。ゲストのメモリ確保を管理する表には、ヒープ先頭からの位置と要求サイズを各 32 ビットで保存します。128 MiB 以上の実行ファイルでは同時に管理できる確保件数が 1,048,576 件になりました。アドレスの範囲を検査してから変換します。解放済みのアドレスは同じセッション内で再利用しません。

Auto Layout では、横・縦の Visual Format の一部、余白の数値と名前、必須の等式・不等式を扱います。上位のビューに登録した制約でも、親子または兄弟の関係を保てる場合は直近の親を基準に計算します。親が一時的に 0×0 で親の寸法が必要な場合はリサイズ後に再計算します。優先度が 1000 未満の制約やコンテンツの圧縮抵抗・ハギング優先度は保持しますが、最適化には使いません。ボタンは状態に応じて属性付きタイトルを切り替えます。

複数行のラベルは preferredMaxLayoutWidth を使って固有サイズを計算します。レイヤーのキー経由の不透明度、移動量、位置の更新に対応しました。通常のメソッド検索と動的解決で見つからないインスタンスメソッドは、ゲストが forwardingTargetForSelector: を実装している場合、転送先に元の引数を渡します。

プロトコル内のメソッドを個別に調べるときは、採用した親プロトコルも検索します。NSArray のサブクラスを Swift 配列に変換する場合は、ゲストが実装した count と objectAtIndex: を呼び、最大 4096 件を読み取ります。Swift の CheckedContinuation は、対応する配列・辞書の型情報を照合した上で、ARM64 の間接戻り値と間接参照された self を扱います。

実行ファイルが 32 MiB 以上の場合、可変データの上限を HTTP 応答 1 件の上限に合わせました。32 MiB 以上 128 MiB 未満は 2 MiB、128 MiB 以上は 4 MiB です。実行ファイルが 128 MiB 以上の場合はヒープを使った分だけ最大 128 MiB まで確保し、オブジェクト数は 196,608 件までに制限します。この場合に限り、ゲスト内のメモリコピーやゼロ埋めなどは 1 セッションの合計で 128 MiB まで扱います。それ以外は従来の 32 MiB です。各回の命令数と HTTP の送受信量の合計の上限は維持しています。アプリ側でサイズを宣言したクラスには、継承による拡張後のサイズを使い、小さなレコードの確保量を減らしました。

ファイル URL 宛ての NSData の書き込みは、ゲストのメモリ内にあるファイル領域に限定しています。通常の書き込み、アトミック置換、上書き禁止の指定に対応しました。子ビューが未設定のときは追加せず、実際に追加された時点でビューの階層に反映します。

WKWebsiteDataStore はホストから独立しています。ゲスト側の Cookie ストアは読み取り専用で、一覧取得は常に空配列をメインキューで返します。ブラウザの保存領域はなく、対応データの種類とレコードは空で、取得・削除の完了処理をメインキューに渡します。アプリアイコンのバッジ数はゲスト内だけで管理します。

画面遷移を検知すると、次のキュー処理よりも先に新しい画面を描画し、完了処理を次の更新に引き継ぎます。入力直後は実行可能なメインキューの処理を最大8件優先します。ディスパッチキューの一時停止は入れ子で扱い、親キューが停止中はその子の新しい処理も保留します。実行中のブロックはそのまま進みます。停止中のキューへの同期呼び出しは未対応です。

NSBlockOperation は生成時にブロックをコピーし、NSOperationQueue への登録時の優先度を使います。キューの一時停止、開始前のキャンセル、実行中と完了の状態取得に対応しています。1つの操作に複数のブロックを追加する方法と依存関係の指定は未対応です。

Objective-C クラスの配列を返す Swift の継続処理では、配列のストレージ参照を受け渡します。スワイプ認識の方向設定に対応します。ホストからのスワイプ入力は未実装です。

Swift の静的文字列を UTF-8 または Unicode スカラーから変換し、所有権が特定できない配列はコピーします。NSPointerArray のコピーは弱参照を維持します。

## 開発ブランチの画面更新と入力

アプリが起動画面を描画した後は、メインキューのコールバックが戻ったところで処理を区切り、残りは次の画面更新に引き継ぎます。累計ステップ数は維持し、操作や画面更新ごとに命令数を制限します。単一の処理が上限に達した場合は停止します。バックグラウンドの操作キューはセマフォで待機でき、メインキューはその間も実行できます。画面の表示後、バックグラウンドの dispatch ブロックは、画面更新の目安（大きなアプリは 100 万命令）に達すると外側の命令ループで中断できます。スタックとレジスタを保存し、直列キューはそのブロックが戻るまで後続の処理に渡しません。同期呼び出しの途中では画面更新用の分割を行わず、排他ロックを持つ処理には解放まで短い実行枠を追加します。メインスレッドが NSConditionLock の条件を待っている間は、キューから取り出し済みの処理も再開できます。次の画面更新で実行できるコールバックがある場合は、残りの実行枠の約 4 分の 1 をその処理のために残します。画面更新のために中断したブロックは、メイン側の定期的なスレッド切り替えでは再開せず、次の画面更新または明示的な待機で再開します。メインスレッドの同期呼び出しで待機する間は、そのブロックを 16,384 命令ずつ再開し、別の処理が待機を解除できるようにします。C++ の std::thread::hardware_concurrency() はゲストの NSProcessInfo と同じ仮想プロセッサ数の 1 を返します。

NSMutableArray の setArray: は要素の順番と重複を保って内容を置き換え、増加分だけをコレクションの上限に算入します。

ワーカー上の dispatch_apply と dispatch_apply_f は反復番号・キュー・戻り先を保存し、待機が解除された位置から再開します。pthread_cond_timedwait_relative_np はゲストの相対時間で待機し、通知または時間切れの後でミューテックスを再取得します。

アプリが設定したシングルタップの処理を呼び出します。表示中の入力欄がフォーカスを取得すると、画面下に入力用の欄が現れます。文字を入れて「確定」を押すと、アプリに変更と確定操作を渡します。パスワード入力は対象外です。

通知センターは、ゲストの定数文字列を内容で区別します。画面更新のたびに、同じクラスの別の通知を誤って配信していた問題を修正しました。レイヤーの画像は、拡大時に四隅や辺を保つ指定（contentsCenter）に対応します。コレクションビューの構成レイアウトは、1グループに1項目を配置して縦に繰り返す場合に対応しています。推定高さは固定の初期値として使用します。

前の開発版（a14d1ab）では Windows で YouTube 21.51.1 の未ログインのホームを表示し、25回の更新後にも検索欄のタップがゲスト側の処理に届くことを確認しました。検索画面の初期化、検索の送信、結果の描画はそれぞれ別に検証しています。

## IPA自身の表示を確認する実験版

0.31.0-beta.5 はゲストの描画処理を検証する開発版です。0.30.0 の公開動画検索、WebView による一覧、代替のホーム画面は含みません。通常版は [0.30.0](https://github.com/Ikaring45/PlayIPAKit/releases/tag/0.30.0) を使用してください。

YouTube の IPA を選んだ場合は、地球儀から「YouTubeの通信先を入力」を選び、ホストを確認します。「POSTも許可」を有効にして「許可して実行」を押すと、指定したホストにゲスト自身が通信できます。信頼できる IPA だけに許可してください。未ログインのホームには動画が含まれない場合があります。アプリの起動途中で未対応の処理があると、直前の画面と停止理由を表示します。YouTube 本来の動画一覧と再生、iPad 実機での動作は未確認です。

Windows 上の ARM64 インタープリターで YouTube 21.51.1 の IPA を実行しました。未ログインのホーム応答から、IPA が検索欄と案内文のセルを生成し、CTRunDraw で文字を描画しました。390×844 の出力フレームで検索欄の文字、案内の見出しと本文、下部の 4 つのアイコンとタブ名を確認しています。

検索欄のレイヤーの大きさは、ゲストの継承元が返す bounds を使います。レイアウト後にゲストの再描画要求を処理し、画像とタイトルはそれぞれゲストの指定位置に表示します。テキストノードへの代入や文字列の受信だけでは描画しません。

この検証では表示後に命令数の上限に達し、最後に描画できた画面で停止しました。通信の応答や処理順によっては表示前に停止する場合もあります。検索の操作、動画の一覧と再生、iPad 実機の表示は未確認です。

未ログインでも実行できます。ホームの応答に検索欄や案内文だけが含まれることがあります。受信したデータは IPA 自身が処理し、ゲストのビューが描画した内容だけを表示します。処理が途中で止まると、検索欄などの文字列を作成済みでも画面には反映されないことがあります。

## iPad で試す

1. [リリース](https://github.com/Ikaring45/PlayIPAKit/releases/tag/0.31.0-beta.5)から PlayIPA.swiftpm.zip と [Trail.ipa](https://github.com/Ikaring45/PlayIPAKit/releases/download/0.30.0/Trail.ipa) を「ファイル」に保存します。
2. ZIP だけを展開し、PlayIPA.swiftpm を Swift Playgrounds で開きます。初回は GitHub から依存関係を取得します。
3. プロジェクトを実行し、「IPAを追加」で Trail.ipa を選びます。一覧で「実行」を押してください。
4. 「Explore」→「Local train」→「Reservation」で予約画面に進みます。「Book」と「Cancel」で状態を切り替えた後、「‹ 戻る」を3回押すと最初の画面に戻ります。閉じるとゲストの状態は破棄されます。保存コピーの削除は一覧の左スワイプで行います。

## 既存の App への追加

Swift パッケージの URL に次の値を指定し、バージョン 0.31.0-beta.5 を完全一致で選択してください。

    https://github.com/Ikaring45/PlayIPAKit.git

MyApp.swift が ContentView() を呼んでいる場合は、ContentView.swift を次の2行に置き換えます。

    import PlayIPAKit
    typealias ContentView = PlayIPAView

## 試せる IPA

| IPA | 使用する機能 | 期待する結果 |
| --- | --- | --- |
| Post | HTTPS POST | 許可した場合だけサンプルの本文を送信して応答を照合します |
| Network | NSURLSession、HTTP、HTTPS | 通常起動ではオフラインを表示し、許可後は実際の応答を確認します |
| Tasks | Swift Concurrency、MainActor、yield | 中断と再開を経て「Tasks OK」を表示します |
| Records | Core Data、SQLite、4つのコンテキスト | 保存・取得・更新・削除の確認後に「Records OK」を表示します |
| Threads | pthread、共有メモリ、join | 子2本の結果を確認後に「Threads OK」を表示します |
| Static | Swift、最適化された整数配列 | 配列の6番目の値を読み取り「Static OK」を表示します |
| Title | Swift、属性キー、Any、NSDictionary | 青い太字の「Title OK」を表示します |
| Paint | UIKit、UIGraphicsImageRenderer と UIImageView | 白地に、上半分が赤で下半分が青の長方形を表示します |
| Frames | UIKit、AVPlayerLayer と同梱 MP4 | 6秒の無音テスト映像を再生し、Pause と Resume で切り替えます |
| Clip | UIKit、親ビューの clipsToBounds と CALayer.masksToBounds | 青いボタンの中央を押すたびに表示幅が198→326→198ポイントに変わります |
| Trail | SwiftUI の4画面、入れ子の VStack、RailKit → RateKit | 運賃 JPY 210、予約・取消と3階層の往復 |
| Travel | SwiftUI の NavigationStack、VStack、NavigationLink | Open trip → Niigata Station → 戻る |
| Styled | @State、タイトルのフォントと文字色、ボタン | オレンジの Offline → 緑の Connected → Offline |
| Routes | Ticket.framework と UINavigationController | Ticket 210 → Close ticket → Ticket 210 |
| Modal | Ticket.framework と present / dismiss | Ticket 210 → Close ticket → Ticket 210 |
| Panel | SwiftUI の別型の ContentView、VStack、Text、Button、@State | Continue と Reset で見出しも交互に変化 |
| Switcher | SwiftUI の App 直下の Bool 状態 | Off → On → Off |
| Welcome / Greeting | SwiftUI の Text、文字列リテラル、verbatim | Hello, world! または Hello from SwiftUI |
| SceneDemo | UIApplicationSceneManifest、UIWindowSceneDelegate | Scene connected → Scene tapped |
| Layout | Auto Layout の等式8本、IBOutlet、IBAction | 左右32ポイントの余白でボタンを配置し、押すと見出しも更新 |
| SwiftTap | Swift の UIKit アプリ | Swift button → Swift tapped |
| Story / Outlet | Main.storyboardc、viewDidLoad、接続されたボタン | Press here → Storyboard tapped |
| Hello13 / Hello16 / Tap | Objective-C での UIApplicationMain と UIKit | 文字表示またはボタンの色と文言の更新 |
| Prism | 専用の ARM64 描画サンプル | 128×128 の模様と戻り値 42 |

Prism 以外は Examples 内の UIKit または SwiftUI アプリを iPhoneOS SDK でコンパイルし、アドホック署名して IPA にまとめたものです。ホーム画面へ直接インストールするための配布用署名はありません。

## 互換範囲

- 取り込んだ IPA はアプリの Application Support に保存します。外部通信は通常無効で、実行ごとに許可できます。信頼できる自作アプリなどで試してください。
- ARM64 の単一 Mach-O と一部の FAT 形式を読み、LC_MAIN の前にメインイメージの Objective-C の +load、__init_offsets、__mod_init_func を順に解釈します。初期化中に未対応の処理がある場合は、0.6 で到達した箇所より前に止まることがあります。実行ファイルの上限は 256 MiB、メインの仮想スタックは 512 KiB、初期化は3,200万ステップ、以降は1回の処理に50万ステップが上限です。32 MiB 以上のメインイメージは初期化後の上限が1回につき1億1,200万ステップです。同時に管理するメモリ確保の上限は、ヒープの容量 1 MiB あたり 4,096 件で、16 MiB なら 65,536 件、64 MiB なら 262,144 件、128 MiB なら 524,288 件です。1 回の確保サイズ、ヒープ容量、同時確保の件数が上限に達した場合は、それぞれ別のメッセージを表示します。ヒープ・オブジェクト数の上限は32 MiB以上128 MiB未満で64 MiB・98,304件、128 MiB以上で128 MiB・196,608件です。オブジェクトの種類によっては先にヒープの上限に達します。
- SwiftUI は App の初期化と body、単一の WindowGroup、直接の Text、Bool の State、Text をラベルにした Button、中央揃えの Text と Button を持つVStack とその先頭に入れ子になった VStack に限定した実験実装です。ラベルの文字列は IPA 内の実行結果から取得します。文字列キーは元のリテラルを使います。Swift の型情報とメモリ管理を簡略化しており、コンパイラや最適化設定で互換性が変わります。
- Text の .font(.title) と .foregroundColor(.orange / .green) を見出しで扱います。NavigationStack では1画面1リンクを扱います。Text または対応する独自 View に遷移し、独自 View の場合は遷移時にゲストの body を実行します。戻ると直前の画面を復元します。深さの上限は32で、サンプルでは3階層を検証しています。任意の View 階層や NavigationPath には未対応です。
- UIKit は push / pop と present / dismiss による前面コントローラーの切り替えと viewDidLoad、表示・非表示通知の一部に対応します。標準ナビゲーションバー、完了ブロック、シートの形状は再現しません。
- アプリ直下の Frameworks にある Name.framework/Name の ARM64 関数をゲスト内で呼び出せます。@rpath または @executable_path/Frameworks から参照され、シンボル表に関数がある場合が対象です。上限は各64 MiB、16本、メインと合計320 MiB です。同梱 Framework からの依存もたどります。検証した関数は C 形式と Swift の整数演算、定数 NSString の返却です。任意の外部 SDK、動的初期化、独自の通信スタックやストリーミング再生には対応していません。
- Objective-C のクラスとプロトコル、Foundation の数値・配列・辞書・文字列の一部を扱います。設定はセッション中だけ保持します。非同期ブロックの一部はコンテナー内で順番に実行します。ホストの複数コアを使う並列実行、実機のシステム情報や通知機能は再現しません。大きな IPA は端末のメモリ不足で停止する可能性があります。
- SceneDelegate は Info.plist のアプリ用の先頭構成を選び、接続、フォアグラウンド移行、アクティブ化の一部を扱います。複数ウィンドウには対応していません。
- Storyboard は初期シーンのルート直下の UILabel と UIButton が対象です。Auto Layout は左右、上下、中央、幅と高さの必須等式を解きます。Storyboard のほか、コードで NSLayoutConstraint を生成し、親ビューと直下の子ビューの間で制約の追加・解除や定数の変更を行えます。優先度の低い制約は無視し、自由な変数には既存の座標を使います。不等式、セーフエリア、文字の固有サイズ、離れた階層間の制約には未対応です。制約のない UIKit 画面は 390×844 ポイントを基準に表示します。
- 完全な Swift ランタイム、一般的な SwiftUI 修飾子、任意のフレームワーク、システムコール、暗号化された実行ファイルには対応していません。未対応の命令や API では停止するか、実機と異なる動作をする場合があります。

ゲストの端末名とモデルは iPad 固定です。画面寸法は仮想的に390×844ポイント、3倍スケールとし、実機の寸法とは異なります。端末識別子は渡しません。ファイルと設定はセッション内で管理し、App Group は共有しません。Dispatch キューは逐次処理で、実際の並列動作や端末のメモリ状況は再現しません。ゲストの通信は許可したホストへの HTTP・HTTPS に限ります。動画は下記のローカル MP4 に限定しています。

## 0.29 の起動アニメーションとコレクションビュー

- CALayer の actions 辞書をコピーし、NSNull で無効化したキーの問い合わせに対応します。サブレイヤーの挿入順とレイヤーごとの時刻変換を扱います。ラスタライズ設定は保持し、パスはホストの Canvas で描画します。
- CAShapeLayer の線端、結合、線幅、破線、塗り規則と部分描画を扱います。CGPath と UIBezierPath の線分、2次曲線、3次曲線、図形とアフィン変換を実装しました。図形レイヤーへの設定後は元の可変パスを変更しても影響しません。
- CABasicAnimation の数値補間、タイミング曲線、繰り返し、折り返し、開始・完了・中断の通知をゲストの実行ループで処理します。表示中の値は presentationLayer で参照できます。キーフレームアニメーション、マスク、3D 投影、負の再生速度には制限があります。
- 一時ウィンドウが非表示になると、背後にあったウィンドウに戻ります。ビューコントローラーのレイアウト通知と、水平・垂直・サイズのアンカーを使った等式制約を追加しました。
- 縦・横方向の Flow Layout は、画面に入ると初回のセル生成を試みます。横方向では列内に上から下へアイテムを置き、次の列を右に追加します。データソースが forwardingTargetForSelector: で別のオブジェクトを指定したときは、セクション数、項目数、セル取得のそれぞれで転送先を調べます。セルの内容はゲストのコールバックに依存します。

## 0.28 の起動処理と画面遷移

- 前面への移行中に実行する C の dispatch_async、dispatch_group_async、dispatch_group_notify のバックグラウンドブロックに、独立したゲストスタックを割り当てます。グループ待機や NSConditionLock の待機中は他のキューを進め、条件がそろった後に中断位置から再開します。待機中の直列キューでは後続ブロックが先行しません。ホスト上では協調実行です。
- ワーカーから NSArray の makeObjectsPerformSelector を呼んだ場合、要素のメソッドが待機しても、処理済みの要素を再度呼びません。画面の起動中に非同期処理が連鎖した場合は、最大256件でいったん区切り、残りを次の処理に引き継ぎます。キューの容量と総命令数の制限は維持しています。
- コントローラや画面遷移を管理するオブジェクトが定義したナビゲーション用のメソッドを優先します。埋め込みの UINavigationController は読み込み済みの最前面のビューをホストの寸法に合わせます。ゲストが別の親に取り付けたビューは移動しません。
- NSDictionary と NSMutableDictionary の keysOfEntriesPassingTest: とオプション付きの判定を追加しました。ゲストのブロックに元のキーと値、停止フラグを渡し、条件に合うキーを NSSet にまとめます。オプションで並列実行が許可された場合も判定は順番に行います。
- JSON は PNG と同じバンドルとサブディレクトリの範囲内で読み込めます。上限は1ファイル1 MiB、合計4 MiB、256件です。データセットが見つからない場合にアプリ自身が別途 NSBundle でファイルを探す処理にも対応します。NSJSONSerialization の読み込みでは、配列、辞書、文字列、数値、真偽値、null をゲスト内に展開します。
- NSDataAsset はアプリ直下と同梱 .bundle の Assets.car から、名前の一致する非圧縮のデータセットを最大4 MiBまで読み取ります。名前、NSData、型識別子を取得できます。カタログに存在しない場合や未対応の形式は初期化時に nil を返します。
- UIColor の固定色は RGBA、名前付きの色は名前、動的な色はオブジェクトの同一性で比較します。
- UIView の semanticContentAttribute と表示方向の継承に対応しました。nextResponder は読み込み済みのビューとコントローラーから親ビューやウィンドウをたどります。ステータスバーなどの再評価要求はゲスト内でレイアウトを無効化し、ホストのシステム表示は変更しません。
- UIApplication のローカル通知の登録、一覧取得と取り消し、UNUserNotificationCenter の配信済み通知の非同期照会と取り消しをゲストのセッション内で扱います。ホストの通知にはアクセスしません。実際の配信には対応していません。
- 一部のラベルが描画されても、画面全体の構築、タップや動画再生が成功したとは限りません。未対応の処理で停止した場合は、停止理由と最後に取得できた画面を確認してください。

## 0.27 の数値書式と画面表示

- NSIndexSet を使った配列の一括挿入、置換、抽出を追加しました。挿入では変更後の位置を使い、件数と範囲を先に検査します。NSArray の差分から追加と削除を列挙し、移動元と移動先を対応付けられます。空の配列との比較は最大4096要素、両方に要素がある場合は合計1024要素までで、既存の比較回数制限も適用します。
- NSNumberFormatter の numberStyle、ロケール、整数と小数の桁数、丸め、区切り、接頭辞と接尾辞を設定し、数値と文字列を変換できます。変換結果はホストの Foundation に依存します。
- CATransform3DMakeScale などの行列演算と CALayer の transform、sublayerTransform に対応しました。表示には軸に沿った非負の拡大縮小と平行移動を反映します。回転、反転、遠近変換、Storyboard の制約を使う画面では元の矩形を使います。CAGradientLayer の色、位置、始点、終点を保持します。グラデーションの描画は未対応です。
- 細長いバー内でサイズ未設定の UIView に同じ種類の項目が並び、表示対象がすべてゼロ矩形の場合、ゲストの intrinsicContentSize を読みます。合計がバーの長さに収まり、余りが1項目あたり1ポイント以内のときだけ、初回の配置を中央揃えで補います。明示的なフレームや制約を優先します。
- UIView.window は親ビューとルートコントローラーをたどります。一覧ビューから親クラスへの setFrame:、touchUpInside の登録解除、valueForKey: による動的なプロパティの読み出しにも対応しました。
- 起動中のメインキュー処理が終わった時点で、表示範囲に入ったテキストや画像などを含む画面を保持します。後続の処理が停止した場合は、同じウィンドウとルートの直前の画面を残し、停止理由を表示して操作を無効にします。起動に成功した状態とは区別してください。

## 0.26 の通信とウィンドウ

- 複数の URLSession タスクを辞書に登録したとき、タスクごとに対応するデリゲートを検索できます。異なるセッションでタスク番号が重なる場合にも対応します。URL のクエリを繰り返し調べる際は、変更されるまで同じ配列と文字列を使います。
- UIKit ゲストが許可されていないホストや POST に要求を繰り返した際は、最初の4件の後、完了通知を分けて届けます。通信許可は引き続きアプリごとに指定します。
- シーンの用途やバンドルのキーを表す定数をゲストのグローバル変数から読み出せます。継承したアプリとシーンの起動メソッド、起動通知、ウィンドウのスタイルにも対応します。ルートビューが先に作られた場合も、後から読み込まれた場合も、ウィンドウの寸法に合わせます。仮想画面にはステータスバーやホームインジケータがなく、セーフエリアの余白はゼロです。
- UIButton の背景画像を状態別に設定し、タイトルの背面に描画します。NSBundle はサブディレクトリを指定して収録済みのリソースを検索できます。PNG はアプリ本体か直下の .bundle 内で最大8階層までを対象にします。
- CGRectZero などの座標定数と CGAffineTransformIdentity をゲストのメモリから読み出せます。文字列書式の %@ はゲストの description を呼び出し、独自の実装がない場合は型名とゲスト内のアドレスを使用します。
- 可変配列から複数の位置を一度に削除できます。NSPointerArray の列挙では nil の要素も元の位置に残ります。可変文字列の appendFormat: は断片ごとの NSString をゲストに確保せず、既存の文字列に直接追記します。データ比較ではゲストが mutableBytes に直接書き込んだ変更も反映します。

## 0.25 のコピー処理とコレクションビュー

- ゲストが親クラスの `copy` または `mutableCopy` を呼び出すと、NSObject まで到達した場合に元のインスタンスの `copyWithZone:` または `mutableCopyWithZone:` に処理を渡します。親クラスが独自に実装したコピー処理も実行します。
- UICollectionView の `reloadData` でゲストのデータソースにセクション数・項目数・セルを問い合わせます。登録したセルの `contentView` にゲストが置いたラベルなどを画面に接続します。固定サイズで縦方向に並べたセルが対象です。動的な高さ・独自レイアウト・スクロール操作やセルの再利用には対応していません。
- 1回の再読み込みで最大64セクション、合計4,096項目、表示範囲内の128セルまで扱います。
- NSData のバイト列挙ではゲストが確保した領域と範囲をブロックへ渡します。C++ の nothrow 形式のメモリ確保は、ゲストヒープ内で確保できないときに null を返します。
- CTTelephonyNetworkInfo は携帯回線のない構成として扱います。端末の通信事業者情報は読み取りません。
- 画面サイズが決まる前に一覧を読み込んだ場合、項目数を記録し、レイアウトで表示範囲が確定した時にセルを生成します。
- `dlsym(RTLD_DEFAULT, …)` は実装済みの Core Foundation 関数・定数とスレッド名の取得・設定をゲスト内で検索できます。
- `mprotect` はメインイメージの書き込み可能な `__DATA,__data` 内で、16 KiB 単位の読み取り専用への切り替えと復元に対応します。ホストのメモリ保護は変更しません。
- 匿名の `mmap` はゲストヒープ内に読み書き可能・読み取り専用・アクセス禁止のページを作成できます。ページ単位の `mprotect` と部分的な `munmap` に対応します。 `madvise` で書き込み可能な匿名ページを破棄する場合、その内容をゼロにします。解放した領域はセッション中に再利用しません。
- `posix_memalign` は最大64 KiBのアラインメントに対応します。C++ の `__shared_mutex_base` は複数の読み手と単独の書き手のロックをゲストスレッドごとに管理します。
- 4・8・16バイトの反復書き込み、C++ の文字列ストリームへのゲストポインターの出力、`ios_base::clear` による状態の更新に対応します。例外を送出する設定に該当した場合はゲストを停止します。
- ARM64 のベクトル命令 `USHL` と `SSHL` に対応しました。各要素のシフト量は下位8ビットを符号付きで解釈します。 64ビット幅と128ビット幅で論理演算とビット選択も実行できます。 `ADDP Dd, Vn.2D` は2つの64ビット整数の和を1つのレジスターに格納します。
- 各ゲスト命令を順番に実行し、メモリ操作が完了した状態で `DMB`、`DSB`、`ISB` を通過します。
- `LD2`・`LD3`・`LD4` と `ST2`・`ST3`・`ST4` の複数要素を交互に読み書きする形式に対応します。32 MiB 以上の実行イメージは初期化後の上限を2,800万命令に拡張しました。ヒープ上限は32 MiBです。
- `pthread_mach_thread_np`、`pthread_from_mach_thread_np`、`mach_thread_self` はゲスト内だけで使えるスレッドIDとポート番号を扱います。ホストの Mach ポートは利用しません。
- C++ の `__dynamic_cast` はゲスト内の型情報をたどり、基底クラスからの変換や兄弟クラス間の変換を行います。型情報が同じアドレスに解決される場合が対象です。継承関係の探索は深さ64、合計512ノードまでです。
- `NSError` の `isEqual:` はゲストのドメイン、コード、ユーザー情報を比較します。
- ARM64 の `PRFUM` とリテラル形式の `PRFM` をキャッシュの先読み指示として扱います。通常の読み込みとして処理してレジスターの値を書き換えてしまう不具合を修正しました。
- ゲスト内の同じ呼び出し範囲とスタックに限って `setjmp` / `longjmp` と `sigsetjmp` / `siglongjmp` の保存・復帰を扱います。ホストのシグナル配信やマスク変更は行いません。

## 0.24 の POST とセッション管理

- 地球儀ボタンで許可先を入力すると、GET と HEAD を使用できます。本文を送信するアプリには「POSTも許可」をオンにします。許可は指定したすべてのホストに対して今回の起動中だけ有効です。通常の「実行」ではオフラインに戻ります。
- POST の本文は1件512 KiB、1回の起動で合計2 MiB までです。送信試行も合計に含めます。ゲストが指定した本文をそのまま送るため、個人情報を含む可能性があります。送信先のデータを変更する操作もできるため、アプリと宛先の両方を信頼できる場合だけ許可してください。
- AVAssetDownloadURLSession の作成、構成のコピー、デリゲートとキューの保持、タスク一覧の非同期通知、無効化に対応します。識別子を共有するのは同じゲスト内だけです。ホストにバックグラウンドセッションを登録しません。メディアのダウンロードや再開は未対応です。
- 一部の組み込みの辞書や配列は160バイト、文字列や数値などは128バイトの領域を使います。アプリで定義したクラスは従来の領域を確保します。大きなイメージで作成できるオブジェクト数の上限を引き上げ、ヒープとコレクションの上限は維持しています。ゲストのポインタは起動中に再利用しません。
- Dispatch Data の作成・連結・部分取得・マッピングに対応しました。並行キューは待ち状態の間に別の処理を実行でき、メインスレッドの待機中は同じメインキューの処理を再入させません。
- `performSelector:onThread:withObject:waitUntilDone:` はゲストのメインスレッドと共通バックグラウンドスレッドへの転送に対応します。個々の pthread への非同期転送には対応していません。
- `SKPaymentQueue` はゲスト内の空の取引一覧と監視登録だけを扱います。購入機能は無効です。

### 0.24.2 の追加対応

- 配列内の同じオブジェクトを参照で検索できます。範囲内を検索する場合も、元の配列における位置を返します。
- 実行イメージが32 MiB以上の場合、初期化後の実行上限を1,600万命令から2,000万命令に変更しました。初期化の上限は3,200万命令のままです。

### 0.24.1 の追加対応

- 正規表現で全件または最初の一致を検索し、NSTextCheckingResult からグループごとの UTF-16 範囲を取得できます。一致結果の数、保存する範囲の数、処理時間に上限があります。
- NSProcessInfo が返すプロセス番号はゲストの getpid と同じです。ホストのプロセス番号は渡しません。

### POST の動作確認

[Post.ipa](https://github.com/Ikaring45/PlayIPAKit/releases/download/0.25.0/Post.ipa) を取り込み、地球儀ボタンで `httpbin.org` だけを指定します。[サンプル](Examples/Post.m) は固定の15バイト `PlayIPAKit echo` を HTTPS で送信し、返された JSON に同じ値があるかを調べます。実行には外部サービスを使用します。

| 起動方法 | サンプルの表示 |
| --- | --- |
| 通常の実行 | POST offline |
| ホスト名を指定し、POST はオフ | POST not permitted |
| 同じホスト名で「POSTも許可」をオン | 成功時は POST 200 · Echo verified と応答サイズ |

## 外部通信と音声形式

1. [Network.ipa](https://github.com/Ikaring45/PlayIPAKit/releases/download/0.25.0/Network.ipa) を追加し、まず「実行」を押します。通信は既定で無効です。画面に「HTTPS offline」「HTTP offline」と表示されます。
2. 画面を閉じ、同じアプリの地球儀ボタンを押します。許可先に `example.com` と入力し「許可して実行」を押してください。許可はその画面のセッションだけに適用されます。次の通常起動はオフラインに戻ります。
3. [自作サンプル](Examples/Network.m) は HTTPS と HTTP でそれぞれページを要求します。ステータスが200で本文に指定のタイトルがあるときだけ、ゲストの完了ブロックが「Example Domain」と実際の受信バイト数を表示します。サイトの応答は変わることがあります。リダイレクト、通信エラー、[ATS](https://developer.apple.com/documentation/security/preventing-insecure-network-connections) による iOS の平文 HTTP 拒否は別々に表示します。

### 通信が許可される範囲

- 許可するのは信頼する公開サイトのホスト名だけにしてください。カンマ区切りで最大12件、サブドメインは個別指定です。IPアドレス、ポート指定、ユーザー情報、ワイルドカードは受け付けません。接続先はホスト名で照合し、DNS の解決先は固定しません。
- NSURLSession のデータタスクから GET と HEAD、追加許可がある場合は POST を実行します。ホスト側でシステムの TLS 検証を使います。平文 HTTP は暗号化されません。許可した宛先にはゲストが指定するパス、クエリ、一部のヘッダーが届きます。信頼できる IPA だけを実行してください。
- ホストの Cookie・キャッシュ・保存済み認証情報は使いません。認証ヘッダー、自動転送、ストリーミング、任意のソケットには対応していません。セッション設定の一部はゲスト内でだけ保持します。ゲストの Info.plist でホストの ATS 設定は変更できません。
- 1回の実行で最大32回の要求、1件あたり応答本文2 MiB（実行ファイルが128 MiB以上の場合は4 MiB）、ゲストに返す本文は累計8 MiB までです。待ち時間は1件8秒、合計24秒を上限にします。ゲスト内のデータタスクを順番に処理し、応答待ちの間はゲストの他の処理も待機します。
- データタスクの完了時に NSData、NSHTTPURLResponse（ステータス、ヘッダー、MIME タイプなど）、または NSURLErrorDomain のエラーを渡します。通常のオフライン実行は -1009、許可先以外の一般のホストは -1008、受信上限超過は -1103 です。
- 通信経路の照会結果は、今回の許可設定に基づきます。ネットワークを許可した場合に見える `guest0` は仮想インターフェースです。ホストの IP・MAC アドレスをゲストに渡しません。経路の存在だけでは通信成功を判定できません。
- AudioFormatGetPropertyInfo と AudioFormatGetProperty は [デコード可能なチャンネル数の照会](https://developer.apple.com/documentation/audiotoolbox/kaudioformatproperty_availabledecodenumberchannels)（`adnc`）に対応します。ゲストの音声形式を検査し、Apple 環境で AudioToolbox から取得した結果を返します。Windows では形式非対応を返します。ゲストの映像出力は SDR です。

[Network ワークフロー](https://github.com/Ikaring45/PlayIPAKit/actions/workflows/network.yml) では、`live` をオンにしたときだけ自作 IPA から example.com に接続します。通常の単体試験に外部通信は不要です。

## 0.22 の Swift Concurrency

[Tasks.ipa](https://github.com/Ikaring45/PlayIPAKit/releases/download/0.22.0/Tasks.ipa) を実行すると、起動時の「Pending」が「Tasks OK」に変わります。表示の更新は起動処理の完了後です。サンプルは起動中に値を 7 から 11 に変更し、MainActor で 11 × 3 を計算して `await Task.yield()` を呼びます。再開後に 11 を足して 44 になった場合だけ成功を表示します。最初の描画までに処理が終わると「Pending」は見えません。

- [Swift ランタイムのタスク作成処理](https://github.com/swiftlang/swift/blob/main/stdlib/public/Concurrency/Task.cpp) と [非同期呼び出しの定義](https://github.com/swiftlang/swift/blob/main/include/swift/Runtime/Concurrency.h) を参照し、`_swift_task_create` が受け取るゲストのクロージャをキューに登録します。ゲストの ARM64 命令を協調実行し、タスクごとに継続先と作業領域を保持します。MainActor への復帰はメインキューの順序に従います。
- 通常のキュー登録、標準 Actor への切り替え、一時領域の確保と解放、1ワードの TaskLocal の継承、キャンセル状態の照会、`Task.yield()`、非 throwing タスクの結果待ちに対応します。結果型は Void、Bool、Int、UInt、Int64、UInt64 に限ります。
- [継続処理](https://github.com/swiftlang/swift/blob/main/stdlib/public/Concurrency/CheckedContinuation.swift) では、コールバックが待機前と待機後のどちらで返っても再開は1回です。CheckedContinuation での成功値の受け渡しと Error の記録、`[String: Data]` のストレージ参照の受け渡しに対応します。辞書の全操作は実装していません。
- Swift の DispatchQueue.async から既定の QoS と空のフラグでゲストのブロックを登録できます。集合のブロック列挙、仮想ディレクトリの走査、ファイル名・種類などの取得、バックアップ除外フラグの保存にも対応します。ファイルとフラグはゲストのセッション内だけで保持します。dyld のイメージ照会は読み込んだアプリと同梱 Framework を対象にします。
- [VTIsHardwareDecodeSupported](https://developer.apple.com/documentation/videotoolbox/vtishardwaredecodesupported(_:)) は Apple 環境で VideoToolbox にコーデックの対応状況を照会します。VideoToolbox を使えない環境では非対応を返します。この照会だけでは動画のデコードや通信は始まりません。
- 同時に複数のゲスト命令を実行することはありません。優先度によるスケジューリング、TaskGroup、throwing タスクの完了処理、任意の Executor、外部サービスの非同期 API は未対応です。タスクは1セッション256件までで、中断後の再開にもキューの実行回数上限が適用されます。

## 0.21 の Core Data と SQLite

- [Records.m](Examples/Records.m) は [Records モデル](Examples/Records.xcdatamodeld) を使います。4つのコンテキストを作り、文字列と64ビット整数を保存、別のコンテキストで取得して更新、さらに別のコンテキストで確認して削除し、最後の取得が空なら「Records OK」を表示します。[Records ワークフロー](https://github.com/Ikaring45/PlayIPAKit/actions/workflows/records.yml) で iOS 向けにコンパイルしてゲスト内で動かします。
- メインバンドル直下の .momd の現在のバージョンを選び、コンパイル済み .mom のエンティティ、クラス名、属性名、型、任意属性かどうかを読み取ります。ホスト側でアーカイブに指定されたクラスを生成する処理はありません。
- [ストアの追加](https://developer.apple.com/documentation/coredata/nspersistentstorecoordinator/addpersistentstore%28oftype%3Aconfigurationname%3Aat%3Aoptions%3A%29) は SQLite と既定の構成を対象に、コーディネーターごとに1つのストアを扱います。ゲストの仮想 URL ごとに SQLite のメモリデータベースを作り、モデル情報とオブジェクトを専用の2表に格納します。同じ実行セッションなら、ストアを外して同じ URL に再接続するとデータが残ります。実行画面を閉じると消えます。Apple 製の既存 SQLite ファイルの読み込みと移行には対応していません。ゲスト指定の PRAGMA は実行しません。
- [コンテキスト](https://developer.apple.com/documentation/CoreData/NSManagedObjectContext) ごとに別のオブジェクトを管理します。子の保存で親に反映し、最上位の保存で SQLite に書き込みます。追加・変更・削除は1つのトランザクションで処理します。読み取り専用のストアと保存失敗時の NSError にも対応しました。別のコンテキストが同じ行を変更した場合、古い内容に基づく更新と削除を拒否します。
- NSFetchRequest はエンティティ名、単純な比較による絞り込み、並べ替え、取得開始位置、件数の指定に対応します。KVC で文字列、整数、真偽値、浮動小数点数、日時、バイナリデータ、UUID を扱います。リレーションシップの保存、属性の既定値、継承、任意の述語や競合の自動解決には未対応です。1ストアあたり最大4,096行、行のデータは1件512 KiB、合計4 MiBです。
- 文字列がキーの NSDictionary を Swift の `[String: Any]` に変換できます。文字列、数値、配列、辞書などの値をゲスト内の参照として保持し、Swift 側でキーを検索できます。文字列だけを含む NSArray を `[String]` に変換する処理も追加しました。
- Swift の標準 Actor の初期化と破棄、メイン Actor と各 Actor の実行先の識別を追加しました。動的キャストの [ProhibitIsolatedConformances](https://github.com/swiftlang/swift/blob/main/include/swift/ABI/MetadataValues.h) が指定されたとき、グローバル Actor に隔離された準拠は対象から外します。TaskPriority の型情報と Optional のタグを扱います。
- ゲスト内のファイル URL に拡張子を付け、ファイルの存在を確認できます。NSFileManager でディレクトリ直下のファイル、SQLite ストア、サブディレクトリを列挙できます。非表示項目の除外に対応し、リソース属性の先読みは行いません。NSData の読み込みが失敗した場合は NSError を返します。NSCondition はロック、待機、通知、全員への通知に対応し、待機したスレッドはロックを再取得してから処理を再開します。
- Objective-C のプロパティは、インスタンスごとに確保した領域の中で読み書きします。512バイトを超えるサイズのクラスでも、末尾まで8バイトが収まる範囲の参照を扱えます。
- URL の構成要素ごとの許可文字集合と、コピーした文字集合からの除外を扱います。C ロケールの英字の大文字・小文字変換、UTF-16 コード単位の書式指定にも対応しました。

## 0.20 のゲストスレッドとコレクションビュー

- メインバンドル直下の .momd は VersionInfo.plist に従って現在の .mom と照合し、NSManagedObjectModel から [entityVersionHashesByName](https://developer.apple.com/documentation/coredata/nsmanagedobjectmodel/entityversionhashesbyname) を取得できます。0.20 ではモデルのメタデータと NSPersistentStoreCoordinator の初期化までを対象にしていました。
- モーダル画面の表示・終了の処理中に isBeingPresented と isBeingDismissed を参照できます。複数のモーダル画面をまとめて閉じた場合は、それぞれの親子関係を解除します。accessibilityViewIsModal を指定すると、そのビューの表示中は兄弟ビューのラベルを読み上げ対象から外します。CALayer の shadowOffset はレイヤーごとに保持します。影の描画には未対応です。
- [Threads.m](Examples/Threads.m) は子スレッドを2本起動します。親のスタック上に計算結果の39と84が書き込まれ、pthread_join がそれぞれの書き込み先のアドレスを受け取ると、画面に「Threads OK」と表示します。
- pthread_attr_init でゲストのメモリ上に [Darwin の属性レコード](https://github.com/apple-oss-distributions/libpthread/blob/main/src/types_internal.h#L402-L432) を作成します。スタックサイズ、ガードサイズ、デタッチ状態、スコープの設定と取得、属性の破棄を扱います。[Apple の実装](https://github.com/apple-oss-distributions/libpthread/blob/main/src/pthread.c) を参照しています。
- pthread_create はメインイメージの __text にある ARM64 関数へ引数を渡し、共有メモリ上で実行します。ホスト上では1本の実行スレッドを使い、原則2,048命令ごとにゲストの実行を交代します。CPU の汎用・浮動小数点レジスタ、条件フラグ、スタック、pthread のキーに対応する値、スレッドローカル変数、errno、描画コンテキストを切り替えます。終了値の取得、join、detach、終了処理の一部にも対応します。
- 子スレッドがセマフォで待機した場合は状態を保存し、通知を受け取ってから呼び出しの続きに戻ります。pthread の mutex は所有者を追跡し、cond_wait は待機中に mutex を解放し、通知後に再取得します。実行できる処理がなくなると、待機中の仮想時刻を次の期限に進める場合があります。
- 同時に動かせる子は32本、回収前を含めた子の管理数は128本までです。子のスタックは1本8 MiB、合計48 MiBまでです。全スレッドがセッションの命令数とヒープの上限を共有します。実時間の優先度制御、ネストしたゲスト呼び出し内での子の待機、任意の同期 API には未対応です。
- UIKit 画像コンテキストの座標変換行列の取得、UICollectionView の[先読み設定](https://developer.apple.com/documentation/uikit/uicollectionview/isprefetchingenabled)と再利用クラスの登録、スクロール用ジェスチャーの取得、配列と辞書の copyItems 指定、辞書の列挙に対応しました。セルの自動生成やスクロール表示は未対応です。
- UICollectionViewLayout のカテゴリを派生クラスから呼び出せます。NSDate の now、直接のクラスを調べる isMemberOfClass:、重複の回数を保持する [NSCountedSet](https://developer.apple.com/documentation/foundation/nscountedset) の基本操作にも対応しました。NSLog と NSLogv はゲスト内で書式を処理し、ログ本文を破棄します。
- NSArray を単一の Objective-C プロトコル型の Swift 配列に変換する際に、ゲストのプロトコル表と各要素の準拠を確認します。Swift 固有のプロトコルや複数プロトコルの合成は対象外です。
- SQLite の[名前付きメモリデータベース](https://www.sqlite.org/inmemorydb.html)の共有を起動後の初回の重複接続時にテストします。共有できる環境では、同じ名前のデータを複数の接続から操作できます。接続の合計上限は16です。ゲストが指定したパスはセッション内の検索に使い、SQLite に渡す識別子はコンテナー内で生成します。共有できない環境では重複した接続に SQLITE_BUSY を返します。接続を開けなかった後の、NULL に対する [sqlite3_errcode とエラー文の取得](https://github.com/sqlite/sqlite/blob/master/src/main.c) にも対応しました。
- Foundation のエラー説明用のキーを解決し、単純な述語でゲストのプロパティを整数や真偽値と比較できます。複合条件は未対応です。
- ゲストには Keychain を提供しません。照会や更新は [errSecNotAvailable](https://github.com/apple-oss-distributions/Security/blob/main/base/SecBase.h) を返し、端末の保存データにアクセスしません。

## 0.19 の Swift 辞書とビューの読み込み

キーが64ビットの列挙型で、値が Objective-C プロトコルに準拠するオブジェクトを弱参照する単一フィールドの Swift 構造体の場合に、辞書の領域を確保・拡張できます。列挙型のメタデータと値のフィールド記述から配置を確認できる場合に限ります。再ハッシュと要素の挿入は IPA 内の命令が行います。キーがローカルのクラスで値が Objective-C プロトコルの配列の場合にも対応します。どちらの辞書も NSDictionary への変換には対応していません。

弱参照を持つ構造体は8バイト、その Optional は9バイトで、配列に並べたときの間隔はそれぞれ8バイトと16バイトです。参照先が nil の構造体と、Optional 自体が nil の場合を区別します。ゲストのオブジェクトはセッション終了まで保持するため、実機の ARC による解放と弱参照の自動消去は再現しません。

NSArray と NSMutableArray から Swift の [Any] やクラス参照の配列への変換は、対応するオブジェクトを最大4,096件まで、変換時の順序と型で保存します。NSString の characterAtIndex: は UTF-16 単位で読み取ります。

NSArray の sortedArrayUsingSelector: と NSMutableArray の sortUsingSelector: は、対応する比較メソッドをゲストから呼び出して最大4,096件を安定ソートします。NSMapTable のキーを複数回に分けて列挙できます。

Swift の Error は、対応する64ビット列挙型での送出、NSError への変換、元の型へのキャストを扱います。NSError のドメインには型名を、コードには格納されている整数値を使います。独自のエラードメインと追加情報の生成には未対応です。

アプリ独自の window と view の取得処理を優先し、クラス名が Controller で終わらない派生クラスでも親クラスをたどって loadView を呼び出します。UIView の派生クラスで init を継承している場合は、対応する initWithFrame: にゼロのフレームを渡します。

UIButton の sizeToFit はゲストの sizeThatFits: があれば、その処理を呼び出して元の座標に新しい寸法を適用します。標準ボタンではタイトル・画像・余白から寸法を概算します。ボタンの横方向の文字寄せは左から右への配置を想定し、縦方向の指定は値の保存のみです。UILargeContentViewerInteraction はビューへの登録と付け替えを扱います。拡大表示は行いません。

UILabel の文字サイズと行数から intrinsicContentSize と sizeThatFits: を概算し、sizeToFit と中心位置の変更をビューに反映します。フォント固有の字幅や単語単位の改行は再現しません。ジェスチャー認識オブジェクトの登録と付け替えを管理しますが、実際の指の動きによるパン認識には未対応です。

ビューの親子判定と座標変換は、回転・拡大縮小・スクロールを含まない階層が対象です。CALayer の bounds、position、anchorPoint と frame を相互に反映し、UIButton の選択状態に応じて画像を切り替えます。画像のテンプレート着色は未対応です。

クラス参照を要素とする Swift Set の初期確保とコピー、拡張に対応します。ContiguousArray のうちオブジェクト参照の配列を対象に、容量確保、追加、NSArray への変換に対応しました。弱参照構造体の配列は、対応する型情報がある場合にコピー・移動・破棄を行えます。malloc_size はゲストで確保した領域の先頭アドレスに対して、その領域のサイズを返します。

UICollectionViewFlowLayout のセクション余白、セル・ヘッダー・フッターの寸法、行間、スクロール方向、装飾ビューのクラス登録をレイアウトごとに保持します。UICollectionView にレイアウトを設定し、寸法変更時に再配置が必要な状態として記録します。セルの自動生成、再利用、実際の配置やスクロールには未対応です。

ARM64 のベクトル比較 CMEQ は8・16・32・64ビット、符号なし最大値の集約 UMAXV は8・16・32ビットの要素を扱います。UIView と UIViewController の派生クラスで独自の比較処理が無い場合、NSObject の isEqual: は同じゲストオブジェクトへの参照かを判定します。

Mach セマフォはゲスト専用の32ビットのポート名を使い、作成・待機・通知・破棄に対応します。ゲスト内で実行可能な処理からの通知で待機を解除します。ホストのポートは使わず、無期限の待機を解除する処理がない場合は停止します。時刻指定の待機は実時間の経過を保証しません。

MPRemoteCommandCenter の再生・スキップなどの操作とコールバックはゲスト内で管理します。グループセッションは利用できない状態として GroupStateObserver を初期化します。端末への登録やヘッドセットからの操作、SharePlay、オンライン再生は行いません。

## 0.18 の待機処理と状態の保存

- Dispatch セマフォの作成、シグナル送信、即時・期限付き・無期限の待機に対応します。待機中は実行できる別のキューの処理を順に進め、1回のシグナルを1件の待機に割り当てます。実際の並列処理やタイマーの進み方までは再現しません。実行できる処理が尽きると期限付き待機ではタイムアウトを、解除不能な無期限待機ではエラーを返します。
- 通知設定の問い合わせにゲスト専用のオブジェクトを渡して完了処理を実行します。通知の許可は未確認で、配信は未対応です。バッテリー監視設定もゲスト内だけで記録し、電池残量と状態は不明のままです。
- NSDictionary の値によるキーの並べ替え、NSString の可変長引数による初期化、パス要素からのゲストファイル URL の組み立て、長さ指定の C 文字列コピーに対応しました。
- 辞書や配列をゲストの仮想ファイルへバイナリ形式のプロパティリストとして保存できます。上限は4 MiB です。循環参照や文字列以外の辞書キーがあれば、保存済みの内容を変更せずに失敗します。保存先はセッション内のメモリに限ります。
- メインイメージの書き込み可能なデータセグメントにある `crashpad_info` は、4 KiB 以内でファイルに格納されたレコードに限りゲストメモリで更新できます。端末のクラッシュハンドラーの登録やレポート送信は行いません。
- `sysctl` と `sysctlbyname` の一部の読み取り要求にゲストの値を返します。`kern.osversion` は仮想ビルド名 `PlayIPA18`、`kern.osproductversion` はゲスト OS のバージョン、`hw.machine` は `arm64` です。ホストの設定変更や任意のシステム情報の取得はできません。
- `snprintf` と `vsnprintf` の整数や文字列の書式、C++ の文字列比較、途中への挿入、同じ文字を繰り返し追加する処理に対応しました。`mkdir` はゲストの `/App` 配下に限り、仮想ディレクトリを1階層ずつ作成します。`stat` と `lstat` はゲスト内の種類とサイズを返し、アクセス権や時刻は簡略化しています。
- 仮想ファイルとディレクトリの拡張属性をセッション内で読み書きできます。上限は1件64 KiB、合計1 MiB、1,024件です。`uuid_generate` と `uuid_generate_random` で新しい UUID をゲストメモリに書き込みます。
- `open_dprotected_np` が要求する iOS のファイル保護は実装していません。`ENOTSUP` を返し、保護のないファイルへの置き換えは行いません。
- Darwin arm64 の libc++ の `std::ostringstream` で、構築時の仮想基底への位置計算、`ios_base` の初期状態、既定ロケールと1文字の変換、出力前の状態確認、整数の出力、出力専用 `basic_stringbuf` へのバイト列書き込みに対応しました。任意の仮想メソッドやロケールの機能全般は扱えません。
- 出力専用の文字列ストリームの1文字出力、同期、破棄の一部に対応しました。`fputs` と `fflush` の標準出力・標準エラーはゲスト内で破棄し、端末には出力しません。
- ゲスト内の `NSError` の書式展開では、ドメイン、エラー番号、指定された説明文を扱います。`userInfo` 全体は展開しません。`object_getClassName` が返す名前の格納先もゲストのメモリです。
- `UIApplication` のバックグラウンド更新間隔はセッション内に記録します。更新の許可状態は「拒否」で、ホストの起動や定期的な通信を予約しません。
- Swift の標準の空配列と、ゲスト内で管理するオブジェクト配列を `NSArray` に変換します。配列要素は最大4,096件で、変換後は元の配列の変更に影響されません。任意の値型の変換は未対応です。
- 名前が Controller で終わるクラスの最初のビュー取得時と、画面を表示する際に、ゲストの `loadView` と `viewDidLoad` を順に解決します。ビューを再度取得した場合は既存のビューを返します。ビューが設定される前の再帰呼び出しはエラーになります。
- `NSMapTable` のキーと値のオプションを指定する初期化に対応しました。ゲストオブジェクトの寿命はセッション単位で、弱参照の解放タイミングは再現していません。
- `localtime_r` と `gmtime_r` は UTC で1601年から9999年までの時刻を対象に、現地時刻または UTC の各フィールドをゲストの `struct tm` に書き込みます。
- `CFStringGetBytes` は UTF-16 の範囲と変換後のバイト数を区別します。UTF-8、UTF-16、ASCII、ISO Latin 1 の一部を扱い、出力バッファが小さいときは入る範囲を返します。
- ARM64 の `SQXTN` と `UQXTN` で符号付き・符号なしの整数の幅を縮め、格納可能な範囲に収めます。時間帯の次の夏時間切り替え日と、指定日の夏時間による時差も取得できます。
- ゲスト専用の Mach ポート番号、受信権、送信権の参照数を管理します。最大1,024件で、セッションを終了すると破棄します。ホストとの通信や実際の Mach メッセージ送受信は行いません。

## 0.17 の Swift 静的オブジェクト

- `_swift_initStaticObject` はメインイメージの書き込み可能な領域で、型情報と参照カウントを一度だけ初期化します。元の IPA とオブジェクトの後続データは変更しません。対象は解決済みのゲストクラスと、ゲスト内で生成した型メタデータです。
- `_findStringSwitchCase` は静的な UTF-8 文字列の配列から最初の一致を探します。文字列は1件あたり最大65,536バイト、配列は最大4,096件です。キャッシュ付きの別の関数には未対応です。
- NSDictionary のキーに使われるグローバルブロックは、コピー後も同一の参照として扱います。Swift から Objective-C の型へ変換するときは、コピー済みのブロックやグローバルブロックを NSObject として扱えます。
- `_swift_initStackObject` はゲストが確保したスタック領域内にヘッダーを作ります。直接の retain と release を記録し、`_swift_verifyEndOfLifetime` が呼ばれた場合に参照が残っていないか確認します。Swift 全体の参照カウントやデストラクターの実行は再現していません。
- `AnyHashable` のうち、ブロックと通常の NSObject の参照をキー、Objective-C のオブジェクトを1つ受け取って Bool を返すブロックを値とする辞書を扱います。キーの比較とハッシュ計算は同じゲスト内の参照に基づきます。任意の Swift の値型やカスタムの等価判定には未対応です。
- ARM64 の `LD1R` で指定された大きさの要素を1つ読み込み、各レーンに複製します。`FMINNM`、`FMAXNM`、`FCVTZS`、`FCVTZU` は単精度と倍精度のベクトルに対応します。
- `NSTimeZone` の `timeZoneWithAbbreviation:` で認識できる略称を時刻の書式設定に使えます。
- `_swift_deallocPartialClassInstance` は初期化に失敗したクラス自身を対象とする場合に限り、型・サイズ・アラインメント・参照数を照合してゲストの登録を解除します。スーパークラスまでさかのぼる解放には未対応です。
- `UNUserNotificationCenter` の保留中リクエストの一覧取得・削除はゲスト内だけで処理します。初期状態は空で、通知の新規予約、配信や端末の通知へのアクセスには対応しません。
- `NSPointerArray.weakObjects()` 相当の配列では、ゲスト内で解放を追跡できる要素を空のスロットとして扱い、`compact` で詰めます。Objective-C の全オブジェクトの寿命は追跡できません。
- [Static の試験](https://github.com/Ikaring45/PlayIPAKit/actions/workflows/static.yml) は Swift の最適化を有効にして自作 IPA をビルドし、初期化関数のインポート、ゲストでの実際の呼び出し、ラベルの文字と位置を検査します。

## 0.16 の Swift 辞書と周辺機能

- NSFileManager の `attributesOfFileSystemForPath:error:` はゲストの仮想ファイル領域の容量と空きを返します。通常ファイルは合計64 MiB、最大4,096件です。ゲストが開いた同梱 MP4 はこの領域に含み、SQLite は別に管理します。端末のディスク情報は参照しません。

- Swift の辞書の格納領域をゲストのメモリ内に確保します。型記述子を読み、文字列をキー、配列を値にする辞書のほか、キーが Swift の String または NSString 参照を1つ持つ構造体で値が Any の辞書を扱います。要求容量は1〜4,096件です。拡張時に要素を移すのはゲストの Swift コードです。
- 対応する Any の辞書を NSDictionary に渡し、同じゲストが書き出した変更のない辞書を Swift 側に戻せます。任意の構造体を含む値の変換、識別できないキーや型情報は未対応です。
- [Title の試験](https://github.com/Ikaring45/PlayIPAKit/actions/workflows/title.yml) は Swift で空の辞書に UIFont、UIColor の順で追加します。ナビゲーションバーにタイトルの属性を設定し、取り出した2つのオブジェクトが元と同一なら「Title OK」と表示します。この試験ではゲストが設定したラベルを検査します。

- UIKit の親クラスに追加されたカテゴリのメソッド、Swift のクラス制約付き Objective-C プロトコルの一部、プロトコル自身が宣言したメソッドの一覧を扱います。ビューの固有サイズが変わると親ビューにも次回のレイアウトを要求します。

- UIView の一部のアニメーション API ではゲストの変更ブロックを同期実行し、完了ブロックをメインキューに登録します。実時間の遅延や中間フレームの補間、繰り返しは未対応です。

## 0.15 の画像読み込みと描画

- [UIGraphicsImageRenderer](https://developer.apple.com/documentation/uikit/uigraphicsimagerenderer) のサイズと倍率を受け取り、ゲストの描画ブロックを同期実行します。出力した PNG を UIImage として返します。1面あたり各辺4,000画素、合計4,194,304画素まで、描画コンテキストは同時に4つまでです。
- ビットマップへの描画は、8ビットの RGB または RGBA で非インターレースの PNG が対象です。拡大縮小、反転、着色、透明度、マスク、矩形の塗りつぶしと一部の合成モードを扱います。回転、広色域、ベクター画像や任意の Core Graphics 命令には対応していません。
- .app と直下の .bundle の Assets.car を個別に検索します。名前空間付きの名前、倍率、画像アトラスの切り出し位置を読み、[LZFSE](https://developer.apple.com/documentation/compression/compression_lzfse) 形式のグレースケールとアルファの組み合わせ（GA8）の一部を復元します。未対応の形式は画像として返しません。カタログは1個24 MiB、合計32 MiB、64個までです。
- [Paint の試験](https://github.com/Ikaring45/PlayIPAKit/actions/workflows/paint.yml) では 4×2 画素の自作 PNG を 160×100 画素の中に拡大して描画します。ゲストが UIImageView に設定した画像を読み出し、透明な余白を含む全16,000画素を照合します。

- UIImage のコマ列と再生時間を保持し、同じ大きさの画像を最大256コマまで繰り返し表示します。キャップの余白は読み書きできますが、9分割での引き伸ばしやタイル描画は未対応です。
- 音声セッションはゲストごとに仮想スピーカー1つ、入力なしで扱います。AVRouteDetector を有効にしても、ホストの機器検索、マイク利用、音量の変更は行いません。

## 0.14 のアドレス変換とローカル動画

- [inet_addr と inet_aton](https://developer.apple.com/library/archive/documentation/System/Conceptual/ManPages_iPhoneOS/man3/inet_addr.3.html) は IPv4 の数値表記をネットワークバイト順に変換します。1〜4個の要素と10進・8進・16進表記を扱い、16ビットと32ビットのバイト順変換にも対応します。アドレスの変換で外部への通信は発生しません。
- ARM64 の FCCMP と FCCMPE で単精度と倍精度の条件比較とフラグ設定を行います。浮動小数点の例外トラップは未対応です。単精度レジスター間の FMOV も追加しました。
- キー付き保存では、同じゲストセッション内でデータとカスタムオブジェクトの一部を復元できます。NSData に格納するのはセッション固有の識別子です。Apple のアーカイブファイルの読込や別セッションとの互換性はありません。ゲストの C++ 共有参照と弱参照の一部を処理します。
- NSArray の比較ブロックによる並べ替えと、関連オブジェクトのコピーに対応しました。UIImage と UIImageView はアプリ直下または直下の .bundle にある単独の PNG を扱います。各辺4,000ピクセル、1枚4 MiB、合計8 MiB、512枚が上限です。
- メインの .app 直下から最大8本、合計16 MiBまでの MP4 をゲスト内に取り込みます。AVPlayer、AVPlayerItem、AVURLAsset と [AVPlayerLayer](https://developer.apple.com/documentation/avfoundation/avplayerlayer) の一部を扱います。表示は固定フレームで同時に2面までです。MP4 の構造とファイル内参照を確認し、再生時は一時フォルダーに固有のコピーを用意します。再生の終了処理でコピーを削除します。[外部のメディア参照](https://developer.apple.com/documentation/avfoundation/avassetreferencerestrictions/forbidall) は禁止しています。HLS、外部の動画、分割 MP4、再生位置の取得・シーク、再生終了やデコード状況のゲストへの通知には対応していません。
- [Frames の試験](https://github.com/Ikaring45/PlayIPAKit/actions/workflows/frames.yml) では自作のアプリから動画の再生、一時停止、再開を要求し、macOS 上の AVPlayer から時間の離れた3フレームを読み取ります。収録した無音テスト映像は次のコマンドで生成しました。

    ffmpeg -f lavfi -i "testsrc2=size=320x180:rate=24:duration=6" -an -pix_fmt yuv420p -c:v libx264 -preset slow -crf 27 -g 24 -movflags +faststart -map_metadata -1 Examples/Frames.mp4

## 0.13 の描画と通信処理

- [CALayer.masksToBounds](https://developer.apple.com/documentation/quartzcore/calayer/maskstobounds) と [UIView.clipsToBounds](https://developer.apple.com/documentation/uikit/uiview/clipstobounds) の設定を共有します。ビューの初期化中に独自レイヤーから指定した場合も対象です。親の矩形を順に重ね、表示範囲だけを切り取ります。テキストの位置と元の幅は維持します。表示範囲のないボタンはタップできません。角丸マスク、任意のパス、回転やスクロールによる座標変換、独立した CAShapeLayer の描画は未対応です。
- [Clip](https://github.com/Ikaring45/PlayIPAKit/actions/workflows/clip.yml) は自作の Examples/Clip.m を iPhoneOS SDK でビルドします。取り込み後の IPA と元のバイト列を比較し、2回タップして状態を検証します。macOS の ImageRenderer で2枚を描画し、ボタン両端のピクセルを比較します。
- setNeedsLayout で要求されたゲストの layoutSubviews をレイアウト時に呼びます。ビュー階層の並べ替え、透明度とラベルの行数・縮小率、一部のアクセシビリティ設定、ナビゲーション項目の保持に対応しました。独立したレイヤーの親子関係、色、線幅、不透明度はゲスト内に保持します。
- ARM64 の FABD は単精度・倍精度のスカラーとベクトルに対応します。NSTimer でターゲットとセレクターを指定できるようになりました。Darwin 通知はゲスト内に閉じ、端末のシステム通知は扱いません。
- NSPredicate はゲスト内のキーを最大8階層までたどる単一比較に対応しました。任意の検索式は評価しません。[UIApplication の継続タスク](https://developer.apple.com/documentation/uikit/uiapplication/beginbackgroundtask%28withname%3Aexpirationhandler%3A%29) はゲスト内の識別子とブロックの保持、終了時の解放までに対応します。実機のバックグラウンド実行時間の延長と期限切れの通知は行いません。
- [KVO](https://developer.apple.com/library/archive/documentation/Cocoa/Conceptual/KeyValueObserving/Articles/KVOBasics.html) はゲストの単一キーの登録、初回通知、手動通知、一部の標準形式のセッター、登録解除に対応します。複合キーパスやコレクションの差分通知には対応していません。dispatch_queue_create_with_target のバージョン付きシンボルでも親キューを保持します。
- NSURLSession のデータタスクはゲスト内ファイルの読み込み、完了ブロック、一部のデリゲート、停止・再開・取り消しに対応しました。0.13 当時と 0.23 の通常起動では、HTTP と HTTPS は外部へ送信せず、NSURLErrorDomain の -1009 を返します。ホストのファイル、Cookie、認証情報は共有しません。インターネット上のフィード取得や動画の再生には対応していません。

## 0.12 の起動処理とリクエストの組み立て

- 仮想タスクの task_get_exception_ports に対応しました。同じ例外処理設定をまとめ、ゲストが指定した件数内でマスク、ポート、動作、スレッド状態の形式を返します。[XNU の照会処理](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/kern/ipc_tt.c#L4380-L4467) を参照しています。端末の Mach ポートにはアクセスしません。例外ハンドラーの登録や通知の配送は未対応です。
- Swift で生成したクラスの情報を保持し、AnyObject からの型変換、空辞書と NSDictionary の橋渡しに一部対応しました。Objective-C のプロトコルを型引数に取る、格納プロパティのない NSObject 直下のジェネリッククラスについて、対応する形式ならゲストのメソッドを呼び出せます。Swift のルートクラスで、クロージャ、Objective-C の参照、値あり・なしの2ケースを持つ列挙型がこの順に並ぶ構成にも限定的に対応しています。
- ゲストのメモリ上のファイルを読み取り専用で開けます。SystemVersion.plist はゲストの OS バージョンから生成します。ホストのファイルは開きません。標準出力と標準エラー出力の内容は保存しません。pthread のミューテックスには通常、エラーチェック付き、再帰可能の各属性を指定できます。
- Swift のクロージャについて、ネイティブ参照の保持・解放と、コピーした Objective-C ブロックの最後の解放時に呼ばれる処理を追跡します。完全な ARC は未実装です。シーン接続後は connectedScenes、openSessions とウィンドウ一覧を取得できます。
- アプリ直下の .bundle の Info.plist と、アプリまたは各バンドル直下の言語別 .strings をメモリに読み込みます。対象は合計8 MiB、最大2048件です。Assets.car の読み込み、バンドル内の実行ファイルの起動には対応していません。
- UIColor から受け取った RGBA 値を画面の文字色や背景色に反映します。
- [autoresizingMask](https://developer.apple.com/documentation/uikit/uiview/autoresizingmask-swift.property) で指定した可変の余白と幅・高さに、親ビューのサイズの変化を元の長さに応じて分配します。親ビューの操作を無効にすると子ボタンもタップできません。
- ゲストが layerClass で指定した CALayer のサブクラスを呼び出し、ビューとの間でフレームと表示状態を共有します。レイヤーの合成や影の描画は未対応です。UIButton の有効・選択・押下状態と、タイトルのシステムフォントのサイズ・太字を扱います。NSCache はセッション内の保存、参照、削除のみです。
- UIView などの裏側にある CALayer のフレーム、非表示状態、親子関係をビューと共有します。allowsGroupOpacity と allowsEdgeAntialiasing には設定を保持します。Core Animation による合成、アニメーションや動画描画は未対応です。
- NSNotificationCenter の既定のセンターから、同じゲスト内のセレクターやブロックへ同期通知を送れます。別キューへの同期配信には対応していません。
- CoreFoundation の一部の関数をゲストの dlopen と dlsym から参照できます。参照先は GuestCoreFoundation.swift に列挙した実装に限定します。プロパティリストはキーと値が文字列の辞書を扱います。端末の動的ライブラリの読み込みは行いません。
- 文字列の書式指定、部分置換、パーセントデコード、配列の逆順列挙、空の NSData と NSNumber の文字列化を追加しました。ゲストのトラッキング状態は制限中で、広告識別子はすべてゼロです。
- NSURLComponents のパスとクエリ項目、NSMutableURLRequest のメソッド、タイムアウト、ヘッダー、本文などをゲスト内で保持できます。0.12 ではリクエスト送信、応答の受信、動画取得と再生が未対応でした。

## 0.11 の SQLite と起動処理

- sqlite3_open でゲスト専用の [メモリ上の SQLite](https://sqlite.org/inmemorydb.html) を開きます。/App/ 以下のパスはセッション内の識別子です。閉じて同じ名前で開くとデータを引き継ぎます。実行画面を閉じると消去します。:memory: には毎回別のデータベースを割り当てます。
- SQL の準備、パラメーターのバインド、行と列の取得、トランザクション、リセットと終了処理に対応します。名前付きは12個まで、0.11 時点では同じ名前の同時接続は1個までです。ATTACH、拡張の読み込み、ファイル出力、一部の PRAGMA は制限します。既存の DB ファイルの取り込み、永続化、読み取り専用接続、ビジー時のゲストコールバック、sqlite3_exec の行コールバックには対応していません。
- テーブルの移行に使う辞書と配列の比較、整数キーの並べ替え、文字列結合、NSNumber の型取得に対応しました。ブロックのコピー、共有変数、条件による配列や集合の絞り込み、言語と時間帯の取得も一部扱います。オブジェクトの解放時期は実機と異なります。
- 0.11 では HTTP 通信や動画の取得・再生は未対応でした。SQLite が使えることだけではアプリの起動やホーム画面の表示は保証できません。

## 0.10 の互換範囲

- [NXGetLocalArchInfo](https://github.com/apple-oss-distributions/cctools/blob/main/include/mach-o/arch.h) はゲストの汎用 arm64 を返します。ホストの CPU 情報は参照しません。Objective-C の親クラスが大きくなった場合は、子クラスのフィールド位置をアラインメントに合わせて調整します。
- コードで配置した UIView の子孫にあるラベルとボタンの座標、親の非表示、ボタン操作を扱います。スクロール、回転、親による切り抜きは未対応です。
- 画面の表示中は約100ミリ秒ごとに、メインループのブロック式 NSTimer、dispatch_after とタイマーソースの期限を確認します。停止中に過ぎた繰り返しはまとめます。厳密な実行時刻、ループモード、許容時間は再現しません。
- Swift の空コレクション、AnyObject 配列の一部の追加操作、文字列から配列を引く空の辞書の初回確保、メインイメージ内の静的なクラス準拠を扱います。ハッシュ値はセッション内用で、実機と同一の値は保証しません。条件付きの準拠、非空辞書の再配置や一般的なジェネリック型の復元は未対応です。
- URL とセッションの設定をゲスト内に保持し、ネットワーク監視に利用可能な経路がないことを通知します。ホストの通信、Cookie、認証情報や他アプリの登録情報は共有しません。0.10 では HTTP リクエストの送信、動画の取得・デコードが未対応でした。
- Objective-C++ の通常のオブジェクト確保時に .cxx_construct を親から順に実行します。NSConditionLock の条件待機時はゲストのメインキュー以外の処理を最大64件進めて、実際に条件が変わったときだけロックを取得します。別スレッドでの並列実行や完全な同期には未対応です。

## バックグラウンドタスクの検証

0.9 では [BGTaskScheduler](https://developer.apple.com/documentation/backgroundtasks/bgtaskscheduler) の一部をゲスト内で扱います。Info.plist の BGTaskSchedulerPermittedIdentifiers にある識別子で登録し、UIBackgroundModes を確認してアプリ更新と処理の予約をセッション内に保持します。取り消し、予約一覧の取得、完了通知に対応します。

ゲストの UIKit 画面に予約があると「予約タスクをコンテナー内で実行」ボタンが表示されます。押すと開始日時に達したタスクのうち、電源と通信の条件がないものを1件実行します。端末の OS への登録、アプリを閉じた後の自動起動、期限切れの自動通知には対応していません。終了時に予約を破棄します。testScheduledRefresh で登録、取り消し、開始時刻、ARM64 の完了コールバックを検証します。

## Objective-C のクラス初期化

0.8 では初回使用時の [initialize](https://developer.apple.com/documentation/objectivec/nsobject-swift.class/initialize%28%29) を扱います。継承元を先に初期化し、同じクラスの初期化中に再びメッセージが送られても二重に呼びません。メタクラスとカテゴリのメソッド列挙、名前を使ったゲスト内のクラスとプロトコルの検索、スタック上のブロックのコピーに対応しました。ゲストの動的追加メソッドは列挙対象外です。ブロック内の参照の寿命やスレッド間の同期は完全には再現できません。Swift の TaskLocal は1ワードの値を扱う範囲に限られます。

## Swift の nil 変換

[Swift 標準ライブラリ](https://github.com/swiftlang/swift/blob/main/stdlib/public/core/BridgeObjectiveC.swift#L207-L212) に合わせ、Objective-C の nil を Optional<AnyObject>.none として Any に格納します。値のコピー、列挙型の判定、Objective-C に戻すときの NSNull 変換をテストしています。任意の Optional 型の変換には未対応です。

## 検証

[Hierarchy](https://github.com/Ikaring45/PlayIPAKit/actions/workflows/hierarchy.yml) は Trail.ipa をビルドし、9状態のラベルと画面の深さ、Swift フレームワーク2本の実行回数を確認します。

[Advanced](https://github.com/Ikaring45/PlayIPAKit/actions/workflows/advanced.yml) はTravel、Styled、Routes、Modalについて、取り込み後のバイト一致、画面の往復、関数呼び出し回数や文字色を確認し、3状態ずつ描画します。

[Modern](https://github.com/Ikaring45/PlayIPAKit/actions/workflows/modern.yml) は Examples/build-modern.sh で6本の IPA を作り、保存前後のバイト一致、起動、アクション、制約による座標を確認します。SwiftUI の ImageRenderer でゲストの画面を描画します。[SwiftGuest](https://github.com/Ikaring45/PlayIPAKit/actions/workflows/swiftguest.yml) と [UIKit](https://github.com/Ikaring45/PlayIPAKit/actions/workflows/uikit.yml) は従来の Swift と Objective-C の検証です。[Check](https://github.com/Ikaring45/PlayIPAKit/actions/workflows/check.yml) はパッケージのテストと iOS 向けビルドです。iPad 実機の Playgrounds 上での確認は別途必要です。

実装時に参照した資料は [Swift ABI Metadata](https://github.com/swiftlang/swift/blob/main/include/swift/ABI/Metadata.h) と [NIBArchive のテーブル形式](https://reverseengineering.wiki/index.php/Format%3ANIBArchive) です。
