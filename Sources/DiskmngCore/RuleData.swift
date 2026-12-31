// 安全度のルール定義。判定の処理は Rules.swift

/// path はホームからの相対("~/…")か、フォルダ名だけ("name")を指定する
struct RuleDefinition {
    var path: String
    var level: Safety
    var reason: String
    /// 隣にこのいずれかがある場合だけ該当する
    var siblings: [String] = []
    /// 開発者向けの一覧に出す
    var developer = false
}

let ruleDefinitions: [RuleDefinition] = [
    .init(path: "~/Library/Developer/Xcode/DerivedData", level: .regenerable, reason: "Xcode の中間生成物。次のビルドで作り直されます", developer: true),
    .init(path: "~/Library/Developer/Xcode/iOS DeviceSupport", level: .regenerable, reason: "実機接続時に再取得されます", developer: true),
    .init(path: "~/Library/Developer/CoreSimulator/Caches", level: .regenerable, reason: "シミュレータのキャッシュ", developer: true),
    .init(path: "~/Library/Developer/CoreSimulator/Devices", level: .caution, reason: "シミュレータ内のアプリとデータが失われます", developer: true),
    .init(path: "~/.android/avd", level: .caution, reason: "Android エミュレータの本体とデータです", developer: true),
    .init(path: "~/Library/Containers/com.docker.docker", level: .caution, reason: "Docker のイメージとボリュームが失われます", developer: true),
    .init(path: "~/.gradle/caches", level: .regenerable, reason: "Gradle のキャッシュ。次のビルドで再取得します", developer: true),
    .init(path: "~/.npm/_cacache", level: .regenerable, reason: "npm のキャッシュ。再取得できます", developer: true),
    .init(path: "~/.cargo/registry", level: .regenerable, reason: "Cargo の取得済みクレート。再取得できます", developer: true),
    .init(path: "~/.cache", level: .regenerable, reason: "各種ツールのキャッシュ", developer: true),
    .init(path: "node_modules", level: .regenerable, reason: "パッケージの再インストールで戻ります", siblings: ["package.json"], developer: true),
    .init(path: "target", level: .regenerable, reason: "cargo build で作り直されます", siblings: ["Cargo.toml"], developer: true),
    .init(path: ".build", level: .regenerable, reason: "swift build で作り直されます", siblings: ["Package.swift"], developer: true),
    .init(path: "build", level: .regenerable, reason: "Gradle の生成物。次のビルドで作り直されます", siblings: ["build.gradle", "build.gradle.kts"], developer: true),
    .init(path: ".venv", level: .regenerable, reason: "仮想環境。依存の再インストールで戻ります", siblings: ["pyproject.toml", "requirements.txt"], developer: true),
    .init(path: "~/Library/Caches", level: .regenerable, reason: "キャッシュ。必要に応じて作り直されます"),
    .init(path: "~/Library/Logs", level: .regenerable, reason: "ログ。新しいものが書き出されます"),
    .init(path: "~/Downloads", level: .caution, reason: "再入手できないファイルがあるかもしれません"),
    .init(path: "~/Documents", level: .caution, reason: "利用者が作成した書類です"),
    .init(path: "~/Desktop", level: .caution, reason: "利用者のファイルです"),
    .init(path: "~/Library/Application Support", level: .caution, reason: "アプリの設定やデータです"),
    .init(path: "~/Library/Containers", level: .caution, reason: "アプリのデータです"),
]
