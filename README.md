# gemini-auto-approve

macOS の Gemini アプリをバックグラウンドで監視し、エージェントが確認を求めたら「許可」を自動で押す常駐ツールです。

Background watcher for the Gemini macOS app that presses the approval button whenever a task asks for confirmation.

## 動作

1.5 秒ごとに Gemini アプリのアクセシビリティツリーを読み、次の順で操作します。

1. 会話画面（サイドバーとメニューバーを除く）に承認ボタン（`許可` / `今回のみ許可` / `このチャットを許可`、英語 UI では `Allow` / `Allow once` / `Allow for this chat`）があれば押す。
2. なければ、サイドバーで状態が `要確認`（`Needs attention`）の会話を開く。状態は「タイトル、要確認」の形でラベル末尾に付く。次の周回で 1 が承認ボタンを押す。同じ会話を開き直すのは 30 秒に 1 回まで。

`常に許可` は押しません。1 回の依頼への回答ではなく、恒久的な設定の変更になるためです。

## 注意

Gemini は、購入、送金、第三者への送信、規約への同意などの前に確認を求めるよう設計されています。このツールはそれらの確認もすべて承認します。Web ページやメールに埋め込まれた指示でエージェントが意図しない操作をした場合も止まりません。リスクを理解した上で使ってください。

## インストール

Xcode Command Line Tools（`swiftc`）が必要です。

```sh
./install.sh
```

`~/Applications/GeminiAutoApprove.app` にビルドし、LaunchAgent として登録します。初回は「システム設定 > プライバシーとセキュリティ > アクセシビリティ」で `GeminiAutoApprove` をオンにしてください。権限がない間は確認ダイアログを 1 回だけ出し、付与されるまで待ちます。

既定は ad-hoc 署名で、再ビルドするとアクセシビリティ権限を付け直す必要があります。開発用証明書があれば `SIGN_IDENTITY="Apple Development" ./install.sh` で署名すると、再ビルドしても権限が残ります。

ログは `~/Library/Logs/gemini-auto-approve.log` に出ます。

## コマンド

```sh
BIN=~/Applications/GeminiAutoApprove.app/Contents/MacOS/gemini-auto-approve
$BIN run [--interval 秒] [--dry-run]   # 監視（既定）。--dry-run は押さずにログだけ出す
$BIN dump                              # 現在の UI ツリーを表示（ラベルが変わったときの調査用）
```

## アンインストール

```sh
./uninstall.sh
```

## 状態

Gemini for Mac 1.153.4（日本語 UI）で、開いている会話の「許可」を自動で押せることを確認しました。サイドバーから別の会話を開く操作は、まだ十分に検証できていません。

AX の問い合わせはすべて Gemini のメインスレッドで処理されます。そのため、会話全体は走査せず、サイドバーの行ラベルとウィンドウタイトルだけを毎回読みます。承認ボタンは、要確認の会話を開いているときだけ末尾から探します。

## License

MIT
