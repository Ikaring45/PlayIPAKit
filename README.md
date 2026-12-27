# PlayIPAKit 0.3

Swift Playgrounds のアプリ内に IPA を保存し、ARM64 の一部を Swift で解釈します。対応する Swift / Objective-C 製 UIKit アプリでは、IPA 内の main と起動メソッドを実行し、画面を SwiftUI で組み立てます。ボタン操作はゲストのメソッドに戻ります。外部ランチャーは不要です。

## iPad で試す

1. [リリース](https://github.com/Ikaring45/PlayIPAKit/releases/latest)から PlayIPA.swiftpm.zip と Story.ipa を「ファイル」に保存します。
2. ZIP だけを展開し、PlayIPA.swiftpm を Swift Playgrounds で開きます。初回は GitHub から依存関係を取得します。
3. アプリを実行して「IPAを追加」で Story.ipa を選び、一覧で「実行」を押します。
4. 青い「Press here」を押すと、紫色の「Storyboard tapped」に変わるのが期待動作です。「閉じる」でゲストの状態は破棄されます。IPA は残り、一覧で左にスワイプすると保存コピーを削除できます。

## 既存の App に組み込む

パッケージの URL は次の通りです。バージョンは 0.3.0 以降を選んでください。

    https://github.com/Ikaring45/PlayIPAKit.git

既存の MyApp.swift が ContentView() を呼んでいる場合、ContentView.swift を次の2行に置き換えます。

    import PlayIPAKit
    typealias ContentView = PlayIPAView

## 動作範囲

| サンプル | 実行経路 | 確認する表示 |
| --- | --- | --- |
| SwiftTap.ipa | Swift の @main → UIApplicationMain → UIButton | Swift button → Swift tapped |
| Story.ipa | コンパイル済みの Main.storyboardc → Swift の IBAction | Press here → Storyboard tapped |
| Outlet.ipa | IBOutlet → viewDidLoad → IBAction | 見出しが Ready → Action received |
| Hello13.ipa / Hello16.ipa | UIKit の UIApplicationMain → AppDelegate | 青い背景と白い Hello from UIKit |
| Tap.ipa | UIKit の UIApplicationMain → DemoDelegate → UIButton のアクション | タップでタイトルと背景色が変化 |
| Prism.ipa | 専用の描画規約 | 128×128 の模様と戻り値 42 |

SwiftTap、Story、Outlet は Swift、Hello と Tap は Objective-C で書いた UIKit アプリです。ソースは Examples にあります。iPhoneOS SDK でコンパイルし、テスト用にアドホック署名して格納します。端末のホーム画面に直接インストールする配布用 IPA ではありません。これらのアプリには PlayIPAKit への依存や専用の描画規約はありません。

- ZIPFoundation で Payload 内の Info.plist と実行ファイルを読みます。IPA のコピーはアプリ内の Application Support に保存します。アプリから IPA をアップロードする処理はありません。
- ARM64 の単一 Mach-O と一部の FAT 形式に対応します。実行ファイルは最大 128 MiB、仮想スタックは 512 KiB、実行上限は1セッション累計50万ステップです。ステップ数には外部関数の処理も含まれます。
- Objective-C のクラスとメソッド情報を読み、UIApplicationMain、UIWindow、UIViewController、UILabel、UIButton、UIColor などの呼び出しの一部を再現します。画面は仮想 390×844 ポイントで、ルートビュー直下のラベルとボタンが対象です。標準的な UIKit の全挙動は再現できません。
- Swift 製アプリではコンパイラが生成した ARM64 のエントリーポイントと Objective-C 経由で呼べるメソッドを実行します。Swift の文字列変換、オブジェクトのプロパティとランタイム関数の一部を実装しています。メモリ管理や弱参照の寿命は簡略化しています。
- UIMainStoryboardFile で指定された初期シーンの NIBArchive を読み、コンパイル済みの座標を 390×844 に合わせます。ラベル、ボタン、背景色、文字サイズ、太字、touchUpInside、単純な IBOutlet と viewDidLoad が対象です。ゲストのクラスをホストの UIKit にロードする処理はありません。
- SwiftUI ゲスト、SceneDelegate、Auto Layout の再計算、画面遷移、複雑なビュー階層、任意のライブラリやシステムコール、暗号化された実行ファイルには対応していません。未対応の命令や API があると停止したり、実機と異なる動作をしたりします。自作など信頼できる IPA だけで試してください。
- Prism は別経路です。X0 が仮想アドレス 0x10000 の RGBA8 描画領域、W1 が入力値、RET 時の W0 が戻り値です。

## 検証

[Check](https://github.com/Ikaring45/PlayIPAKit/actions/workflows/check.yml) では macOS の swift test と iOS 向けのパッケージビルドを行います。[SwiftGuest](https://github.com/Ikaring45/PlayIPAKit/actions/workflows/swiftguest.yml) と [UIKit](https://github.com/Ikaring45/PlayIPAKit/actions/workflows/uikit.yml) では IPA を新規に生成し、保存コピーの一致、起動処理、ボタン操作をテストします。Mac の ImageRenderer で SwiftUI の描画結果も出力します。いずれも iPad 実機での Playgrounds 起動確認とは別のテストです。

NIBArchive のテーブル形式については [Format: NIBArchive](https://reverseengineering.wiki/index.php/Format%3ANIBArchive) を参考にし、ibtool の出力を検証しています。
