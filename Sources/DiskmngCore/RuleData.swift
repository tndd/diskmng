// 安全度のルール定義。判定の処理は Rules.swift

/// path は次のどれかで指定する。
/// ホームからの相対("~/…")、絶対パス("/…")、末尾の一致("*/a/b")、フォルダ名だけ("name")。
/// marker があるルールは、そのフォルダの中に marker があれば該当する
struct RuleDefinition {
    var path: String
    var level: Safety
    var reason: String
    /// 隣にこのいずれかがある場合だけ該当する
    var siblings: [String] = []
    /// 開発者向けの一覧に出す
    var developer = false
    /// 中にこれがあるフォルダに該当する(path は使わない)
    var marker: String? = nil
    /// 一覧に出す名前。nil ならフォルダ名
    var title: String? = nil
}

// 同じフォルダに複数が該当する時は、先に書いたものを使う。違うフォルダなら深いほうを使う。
// .regenerable は、公式の手段で同じものを取り直せるか、ビルドで作り直せるものだけにする
let ruleDefinitions: [RuleDefinition] = [
    // 開発の道具
    .init(path: "~/Library/Developer/Xcode/DerivedData", level: .regenerable, reason: "Xcode の中間生成物。次のビルドで作り直されます", developer: true, title: "Xcode の DerivedData"),
    .init(path: "~/Library/Developer/Xcode/iOS DeviceSupport", level: .regenerable, reason: "実機接続時に再取得されます", developer: true, title: "実機のサポートファイル"),
    .init(path: "~/Library/Developer/CoreSimulator/Caches", level: .regenerable, reason: "シミュレータのキャッシュ", developer: true, title: "シミュレータのキャッシュ"),
    .init(path: "~/Library/Developer/CoreSimulator/Devices", level: .caution, reason: "シミュレータ内のアプリとデータが失われます", developer: true, title: "シミュレータのデータ"),
    .init(path: "~/.android/avd", level: .caution, reason: "Android エミュレータの本体とデータです。消すと中のアプリとデータは戻りません", developer: true, title: "Android エミュレータ"),
    .init(path: "~/.android", level: .caution, reason: "Android 開発の鍵と仮想端末が入っています。署名の鍵は作り直すと別物になります"),
    .init(path: "~/Library/Android/sdk/system-images", level: .caution, reason: "エミュレータの OS イメージ。SDK Manager で入れ直せます。使う仮想端末は入れ直すまで起動できません", developer: true, title: "Android の OS イメージ"),
    .init(path: "~/Library/Android/sdk/ndk", level: .regenerable, reason: "Android NDK。SDK Manager で同じ版を入れ直せます", developer: true, title: "Android NDK"),
    .init(path: "~/Library/Android/sdk/build-tools", level: .regenerable, reason: "Android のビルドツール。SDK Manager で入れ直せます"),
    .init(path: "~/Library/Android/sdk/platforms", level: .regenerable, reason: "Android の SDK プラットフォーム。SDK Manager で入れ直せます"),
    .init(path: "~/Library/Android/sdk/emulator", level: .regenerable, reason: "Android エミュレータの本体。SDK Manager で入れ直せます"),
    .init(path: "~/Library/Android", level: .caution, reason: "Android SDK です。部品は SDK Manager で入れ直せます"),
    .init(path: "~/Library/Containers/com.docker.docker", level: .caution, reason: "Docker のイメージとボリュームが失われます", developer: true, title: "Docker のデータ"),
    .init(path: "~/Library/Group Containers/HUAQ24HBR6.dev.orbstack", level: .caution, reason: "OrbStack の Docker イメージ、コンテナ、ボリューム、Linux マシンです。消すと戻せません。中身は OrbStack や docker system prune で減らせます", developer: true, title: "OrbStack のデータ"),
    .init(path: "~/.gradle/caches", level: .regenerable, reason: "Gradle のキャッシュ。次のビルドで再取得します", developer: true, title: "Gradle のキャッシュ"),
    .init(path: "~/.gradle/wrapper/dists", level: .regenerable, reason: "Gradle 本体の配布物。次のビルドで再取得します", developer: true, title: "Gradle の配布物"),
    .init(path: "~/.gradle", level: .caution, reason: "Gradle の設定とキャッシュです。gradle.properties に鍵などを書いていることがあります"),
    .init(path: "~/.npm/_cacache", level: .regenerable, reason: "npm のキャッシュ。再取得できます", developer: true, title: "npm のキャッシュ"),
    .init(path: "~/.npm/_npx", level: .regenerable, reason: "npx が一時的に入れたパッケージ。次の実行で再取得します", developer: true, title: "npx のキャッシュ"),
    .init(path: "~/Library/pnpm/store", level: .regenerable, reason: "pnpm のパッケージ置き場。次のインストールで再取得します", developer: true, title: "pnpm のストア"),
    .init(path: "~/.pub-cache/hosted", level: .regenerable, reason: "Dart / Flutter の取得済みパッケージ。pub get で再取得できます", developer: true, title: "pub のキャッシュ"),
    .init(path: "~/.cargo/registry", level: .regenerable, reason: "Cargo の取得済みクレート。再取得できます", developer: true, title: "Cargo のクレート"),
    .init(path: "~/.cache/huggingface", level: .caution, reason: "Hugging Face のモデルとデータ。配布元に残っていれば再ダウンロードできます", developer: true, title: "Hugging Face のモデル"),
    .init(path: "~/.cache/lm-studio", level: .caution, reason: "LM Studio のモデル。配布元に残っていれば再ダウンロードできます", developer: true, title: "LM Studio のモデル(旧)"),
    .init(path: "~/.cache/torch", level: .caution, reason: "PyTorch が取得した学習済みモデル。自分で置いたものは戻りません", developer: true, title: "PyTorch のモデル"),
    .init(path: "~/.cache/whisper", level: .caution, reason: "Whisper のモデル。配布元に残っていれば再ダウンロードできます", developer: true, title: "Whisper のモデル"),
    .init(path: "~/.cache", level: .regenerable, reason: "各種ツールのキャッシュ"),
    .init(path: "/opt/homebrew/share/flutter/bin/cache", level: .regenerable, reason: "Flutter が取得した SDK と実行エンジン。次に flutter を実行すると再取得します", developer: true, title: "Flutter のキャッシュ"),
    .init(path: "/opt/homebrew", level: .caution, reason: "Homebrew で入れた道具です。brew cleanup や brew uninstall で減らせます"),
    .init(path: "/Library/Developer/CommandLineTools", level: .caution, reason: "Command Line Tools。入れ直せますが、それまで git やコンパイラが使えません"),
    .init(path: "/Library/Developer", level: .caution, reason: "全利用者で使う開発の道具です"),

    // ローカル AI
    .init(path: "~/.lmstudio/models", level: .caution, reason: "LM Studio のモデル。配布元に残っていれば再ダウンロードできます。自分で取り込んだり変換したりしたものは戻りません", developer: true, title: "LM Studio のモデル"),
    .init(path: "~/.ollama/models", level: .caution, reason: "Ollama のモデル。ollama pull で取り直せます。自分で作ったものは戻りません", developer: true, title: "Ollama のモデル"),
    .init(path: "~/.lmstudio/extensions", level: .caution, reason: "LM Studio の実行エンジン。消すと入れ直すまでモデルを動かせません。古い版は LM Studio の Runtime 画面で消せます"),
    .init(path: "~/.lmstudio", level: .caution, reason: "LM Studio の会話、設定、モデルが入っています"),

    // コーディング支援の道具
    .init(path: "*/.claude/worktrees", level: .caution, reason: "Claude Code の作業用コピー。コミットしていない変更は戻りません"),
    .init(path: "~/.codex/worktrees", level: .caution, reason: "Codex の作業用コピー。コミットしていない変更は戻りません", developer: true, title: "Codex の作業コピー"),
    .init(path: "~/.codex", level: .caution, reason: "Codex の会話の記録、設定、認証です。会話は消すと戻りません"),
    .init(path: "~/.gemini/antigravity/worktrees", level: .caution, reason: "Antigravity の作業用コピー。コミットしていない変更は戻りません"),
    .init(path: "~/.gemini", level: .caution, reason: "Gemini と Antigravity の会話、設定、作業データです"),
    .init(path: "~/.local/share/claude", level: .caution, reason: "Claude Code の本体。使用中の版を消すと起動できません"),

    // プロジェクトの生成物
    .init(path: "node_modules", level: .regenerable, reason: "パッケージの再インストールで戻ります", siblings: ["package.json"], developer: true),
    .init(path: "target", level: .regenerable, reason: "cargo build で作り直されます", siblings: ["Cargo.toml"], developer: true),
    .init(path: ".build", level: .regenerable, reason: "swift build で作り直されます", siblings: ["Package.swift"], developer: true),
    .init(path: "build", level: .regenerable, reason: "Gradle の生成物。次のビルドで作り直されます", siblings: ["build.gradle", "build.gradle.kts"], developer: true),
    .init(path: ".cxx", level: .regenerable, reason: "Android のネイティブ部分の生成物。次のビルドで作り直されます", siblings: ["build.gradle", "build.gradle.kts"], developer: true),
    .init(path: ".venv", level: .regenerable, reason: "仮想環境。依存の再インストールで戻ります", siblings: ["pyproject.toml", "requirements.txt"], developer: true),

    // 利用者とアプリの場所
    .init(path: "~/Library/Caches", level: .regenerable, reason: "キャッシュ。必要に応じて作り直されます"),
    .init(path: "~/Library/Logs", level: .regenerable, reason: "ログ。新しいものが書き出されます"),
    .init(path: "NetworkCache", level: .regenerable, reason: "Web の通信キャッシュ。必要な時に取り直されます", siblings: ["LocalStorage", "Cookies", "IndexedDB"]),
    .init(path: "~/Library/WebKit", level: .caution, reason: "アプリ内ブラウザの保存データ。ログイン状態が失われることがあります"),
    .init(path: "~/Downloads", level: .caution, reason: "再入手できないファイルがあるかもしれません"),
    .init(path: "~/Documents", level: .caution, reason: "利用者が作成した書類です"),
    .init(path: "~/Desktop", level: .caution, reason: "利用者のファイルです"),
    .init(path: "~/Pictures", level: .caution, reason: "利用者の画像です"),
    .init(path: "~/Movies", level: .caution, reason: "利用者の動画です"),
    .init(path: "~/Music", level: .caution, reason: "利用者の音楽です"),
    .init(path: "~/.Trash", level: .caution, reason: "ゴミ箱の中身。完全に削除すると戻せません"),
    .init(path: "~/.ssh", level: .caution, reason: "SSH の鍵です。消すと接続できなくなります"),
    .init(path: "~/Library/Application Support", level: .caution, reason: "アプリの設定やデータです"),
    .init(path: "~/Library/Containers", level: .caution, reason: "アプリのデータです"),
    .init(path: "~/Library/Group Containers", level: .caution, reason: "アプリ同士で共有するデータです"),
    .init(path: "~/Library", level: .caution, reason: "アプリや macOS が使うデータです"),
    .init(path: "~/Applications", level: .caution, reason: "アプリ本体。「アプリ」の画面から削除すると関連ファイルも消せます"),
    .init(path: "/Applications", level: .caution, reason: "アプリ本体。「アプリ」の画面から削除すると関連ファイルも消せます"),

    // システムの周り
    .init(path: "/Library/Application Support/com.apple.idleassetsd", level: .caution, reason: "macOS の空撮の壁紙とスクリーンセーバの動画。選び直すと再ダウンロードされます"),
    .init(path: "/Library/Application Support", level: .caution, reason: "全利用者で使うアプリのデータです"),
    .init(path: "/macOS Install Data", level: .caution, reason: "macOS のアップデートの作業ファイル。更新の途中なら必要です"),
    .init(path: "/private/tmp", level: .caution, reason: "一時ファイル。実行中のアプリが使っていることがあります。再起動で整理されます"),
    .init(path: "/private/var/folders", level: .caution, reason: "macOS とアプリの一時ファイル。使用中のものがあります。再起動で整理されます"),

    // 中身で判断するもの
    .init(path: "", level: .caution, reason: "Git の作業フォルダ。push していない変更やコミットは戻りません", marker: ".git"),
]
