# PlayIPAKit

Swift Playgrounds 内で IPA を保管し、対応する ARM64 Mach-O の命令を Swift で解釈する実験用パッケージ。外部ランチャーは不要です。一般の iOS アプリを実行する互換環境はまだありません。

## iPad で試す

[リリース](https://github.com/Ikaring45/PlayIPAKit/releases)から PlayIPA.swiftpm.zip をダウンロードして展開し、Playgrounds で開きます。初回は GitHub から依存関係を取得します。Prism.ipa は展開せずに「ファイル」に保存し、「IPAを追加」で選択してください。「実行」で模様と戻り値 42 が出るのが期待動作です。W1 を変更して再実行すると模様が変わります。左スワイプで保存コピーを削除できます。

既存の App に組み込む場合は Swift パッケージ追加で次の URL を指定してください。

    https://github.com/Ikaring45/PlayIPAKit.git

ContentView.swift の全体を次のように置き換えます。既存の MyApp.swift はそのまま使えます。

    import PlayIPAKit
    typealias ContentView = PlayIPAView

## 実行仕様

- ZIPFoundation で Payload/*.app/Info.plist と CFBundleExecutable を参照。保存先はアプリ内の Application Support。端末から外部に IPA を送信しません。自作など信頼できるファイルを使用してください。
- 単一 ARM64、非暗号化、LC_MAIN、実行ファイルは最大128 MiB。先頭からのファイルオフセットで命令を読み、50万命令で停止します。未対応命令は位置と命令語を表示します。
- 専用の呼び出し規約で X0 は仮想アドレス 0x10000 の 128×128 RGBA8 描画領域、W1 は入力値、RET 時の W0 が戻り値。対応するのは MOVZ/MOVK、加減算、論理演算、分岐、画素書き込みなどの一部です。Examples/Prism.s が使用例です。
- dyld、フレームワーク、一般のスタックやヒープ、システムコール、UIKit、SwiftUI ゲストには未対応です。Prism はこの実験用のサンプルで、ホーム画面から起動するアプリではありません。
- macOS で swift test を実行すると、同梱の Tests/PlayIPAKitTests/Prism.ipa を使って保存、再取得、実行結果と削除を確認できます。
