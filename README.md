# diskmng

macOS 向けのディスク把握・削除ユーティリティ(名前は仮)。

- 開いてすぐ、前回の結果から消せる候補と空けられる量を見る(勝手にスキャンは始めない)
- ツリーマップ・サンバースト・リストで占有状況を見る(矢印キーでも操作できる)
- 前回の起動からの増加量と速度を出し、急増などを挙げる
- 削除の安全度を理由つきで表示し、どの画面でも下の帯からまとめて削除する
- 削除は取り消せる。アプリの中からゴミ箱を空にできる
- 大きなファイルを場所に関係なく探す。⌘K でアプリ、ファイル、フォルダをまとめて検索する
- アプリをウィンドウに落とすと、関連ファイルごと削除できる。アプリのない残骸も探す
- 常駐しない。スキャンでは、変化した場所だけを測り直す
- 5つのテーマと、ライト・ダークの切り替え

## 必要なもの
- macOS 15.8 以降(開発と確認は Apple シリコン)
- Command Line Tools(Xcode は不要)

## ビルドとインストール

```bash
./scripts/install.sh
```

`/Applications/diskmng.app` が差し替わります。フルディスクアクセスは任意です。許可しない場合、macOS が保護している場所は「未計測」になります。手元の署名用の証明書(既定は `MenuDrawer Local Signing`、`DISKMNG_SIGN_IDENTITY` で変更)があれば使い、ビルドし直しても許可が引き継がれます。なければアドホック署名になり、ビルドし直すたびに再び許可が必要になります。

## テストと計測

```bash
./scripts/test.sh
```

```bash
swift run -c release diskmng-cli scan ~/Library
```

安全度が「不明」のままの大きい場所は、次で確認できます(アプリの記録の写しを読むだけで、何も変更しません)。

```bash
swift run -c release diskmng-cli unknown /System/Volumes/Data ~/Library/Application\ Support/diskmng
```

## 注意
削除は既定でゴミ箱への移動です。安全度の表示は目安なので、内容を確認してから削除してください。

設計は [docs/design.md](docs/design.md) を参照してください。

## ライセンス
[MIT](LICENSE)
