# PlayIPAKit 0.4

Swift Playgrounds で IPA を追加し、保存したコピーから ARM64 命令を解釈して、対応するアプリの画面を表示します。ボタンを押すとゲスト側の処理を実行します。外部ランチャーやゲスト専用の SDK は不要です。汎用の iOS 実行環境としては開発途中です。

## iPad で試す

1. [リリース](https://github.com/Ikaring45/PlayIPAKit/releases/latest)から PlayIPA.swiftpm.zip と Panel.ipa を「ファイル」に保存します。
2. ZIP だけを展開し、PlayIPA.swiftpm を Swift Playgrounds で開きます。初回は GitHub から依存関係を取得します。
3. プロジェクトを実行し、「IPAを追加」で Panel.ipa を選びます。一覧で「実行」を押してください。
4. 「Continue」で見出しが「Welcome back」に変化し、「Reset」で元に戻るのが期待動作です。閉じるとゲストの状態は破棄されます。保存コピーの削除は一覧の左スワイプで行います。

## 既存の App への追加

Swift パッケージの URL に次の値を指定し、バージョン 0.4.0 以降を選択してください。

    https://github.com/Ikaring45/PlayIPAKit.git

MyApp.swift が ContentView() を呼んでいる場合は、ContentView.swift を次の2行に置き換えます。

    import PlayIPAKit
    typealias ContentView = PlayIPAView

## 試せる IPA

| IPA | 使用する機能 | 期待する結果 |
| --- | --- | --- |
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

- 取り込んだ IPA はアプリの Application Support に保存します。IPA を外部に送信する機能はありません。信頼できる自作アプリなどで試してください。
- ARM64 の単一 Mach-O と一部の FAT 形式を読み、LC_MAIN から実行します。実行ファイルの上限は 128 MiB、仮想スタックは 512 KiB、実行上限は1セッション累計50万ステップです。
- SwiftUI は App の初期化と body、単一の WindowGroup、直接の Text、Bool の State、Text をラベルにした Button、中央揃えの Text と Button を持つ単純な VStack に限定した実験実装です。ラベルの文字列は IPA 内の実行結果から取得します。文字列キーは元のリテラルを使います。Swift の型情報とメモリ管理を簡略化しており、コンパイラや最適化設定で互換性が変わります。
- SceneDelegate は Info.plist のアプリ用の先頭構成を選び、接続、フォアグラウンド移行、アクティブ化の一部を扱います。複数ウィンドウには対応していません。
- Storyboard は初期シーンのルート直下の UILabel と UIButton が対象です。Auto Layout はコンパイル済みの制約から左右、上下、中央、幅と高さの必須等式を解きます。優先度の低い制約は無視し、自由な変数には既存の座標を使います。不等式、セーフエリア、文字の固有サイズ、コードからの任意の制約追加には未対応です。制約のない UIKit 画面は 390×844 ポイントを基準に表示します。
- 完全な Swift ランタイム、一般的な SwiftUI 修飾子、画面遷移、任意のフレームワーク、システムコール、暗号化された実行ファイルには対応していません。未対応の命令や API では停止するか、実機と異なる動作をする場合があります。

## 検証

[Modern](https://github.com/Ikaring45/PlayIPAKit/actions/workflows/modern.yml) は Examples/build-modern.sh で6本の IPA を作り、保存前後のバイト一致、起動、アクション、制約による座標を確認します。SwiftUI の ImageRenderer でゲストの画面を描画します。[SwiftGuest](https://github.com/Ikaring45/PlayIPAKit/actions/workflows/swiftguest.yml) と [UIKit](https://github.com/Ikaring45/PlayIPAKit/actions/workflows/uikit.yml) は従来の Swift と Objective-C の検証です。[Check](https://github.com/Ikaring45/PlayIPAKit/actions/workflows/check.yml) はパッケージのテストと iOS 向けビルドです。iPad 実機の Playgrounds 上での確認は別途必要です。

実装時に参照した資料は [Swift ABI Metadata](https://github.com/swiftlang/swift/blob/main/include/swift/ABI/Metadata.h) と [NIBArchive のテーブル形式](https://reverseengineering.wiki/index.php/Format%3ANIBArchive) です。
