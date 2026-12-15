# 同一 Chrome インスタンス：入力の切り分けと次の候補

[後続試験：AX の待機時間を延ばした陽性対照と、A の IME 中の B 操作](BACKGROUND-AX.md)。

隔離 VM、同一 macOS ユーザー、同一 Chrome ブラウザー PID・使い捨ての単一プロファイル。B を仮想画面に置いた後 A を開き、A の「か」の未確定入力を DOM で確認してから B を操作。A の blur・変換確定は一度でも失敗。前面 PID だけでは同一アプリ内の窓切替を検出できないので、AX のフォーカス窓・窓一覧・ポインタと DOM の変化も記録する。物理入力、ネイティブ Chrome の内部 key 通知、目視は未検証。

## 測定

- **マウス＋IME:** 16 試行を記録し、2 回は未確定入力の準備に失敗して未送信。送信した 14 回で B の DOM 変化は **0/14**。A は全 14 回で変換を維持し、自分宛ての Return で確定した。採取時点で前面 PID・フォーカス窓・窓一覧・ポインタは不変、イベント送信前後のポインタも不変。ただし B が動いていないため、操作としての never-steal 成功ではない。内訳は CGEventPostToPid のドラッグ 2・スクロール 3・右クリック 3・リンク 3、SkyLight のドラッグ 2・スクロール 1。初系列のリンク座標は旧ページで、リンク自体の命中は独立に立証できていない。方針更新後はここで打ち切り、Chrome の raw mouse fields・hover・tablet・eventSource 条件は実行していない。
- **AX の入口:** `AXEnhancedUserInterface` は B 窓で `-25205`（属性未対応）、アプリで `-25208`（未実装）。A の変換を確立できた 2 回とも B の WebArea はない。Chrome の `--force-renderer-accessibility` を追加した AXValue 条件では 3 回とも IME 準備に失敗し、AXValue 操作まで到達せず打ち切った。このフラグが IME 失敗を起こしたとは判定していない。AXSelectedText・パラメーター付き挿入・フォーム AXPress・B のツールバー・AXCancel は未判定。メインメニューは A に作用しうるため実行しなかった。
- **AppKit のキー配送:** B 番号付きのアプリ内 NSEvent と raw キーが `NSApplication.sendEvent:` に入ったが、そこから A の `NSWindow.sendEvent:` → A の `keyDown:` に進んだ。通常窓、`becomesKeyOnlyIfNeeded` の NSPanel、それぞれに窓限定の SLPS レコードを先行させた場合の 4 条件すべて **3/3**。SLPS は各条件で 0 を返し、B 番号付きの down/up としてアプリが受け取ったが、A がキーのままで後続キーの宛先は変わらなかった。対照で B の `NSWindow.sendEvent:` を**プロセス内から直接**呼ぶと、A がキーのまま B のテキストビューが **3/3** で受信。少なくとも fixture では、非キー NSWindow やビュー自体の拒否ではなく、NSApplication からの振り分けが境界。WindowServer 内部の key 状態は直接測っておらず、この結果は Chrome の内部配送を確認したものではない。
- **AppKit のマウス対照:** raw の down/drag/up は B 番号付きで NSApplication に **3/3** 到達。B への down 直後に A は key を失い、B が key になった。Canvas ストロークは 0/3。前面 PID が変わらなくても **仕様不合格**。この現象を Chrome で観測したとは扱わない。対応 [Chromium ソース](https://github.com/chromium/chromium/blob/154.0.8037.93/content/app_shim_remote_cocoa/render_widget_host_view_cocoa.mm#L836) には inactive window での click-through を制限する既定値と、非 main/非 key の mouseMoved を無視する分岐があるが、今回の Chrome 実行時にどこまで到達したかは未判定。

## 優先順位と打ち切り条件

| 順位・層 | 仮説と低コストの判定 | 結果／次 |
|---|---|---|
| 1 アプリの意味操作 | キーではなく同一 PID の対象 AX ノードに配送 | 背面 B の WebArea が取れないため中断。既報で Web の AX 操作を確認したページを使い、**まず IME を使わず**窓ごとの AX ツリーの陽性対照を確立する。得られたら IME と同時の B の編集・検索だけを再試験する。汎用マウスに代わるものではない。 |
| 2 窓の表示と入力を分離 | 従来の SCK の遮蔽前提と初期窓配置を比較し、B を仮想画面へ物理移動せずに扱えるか | [別の既報](../concurrent-window-control/RESULTS.md)では遮蔽中の撮影と、一部の Web AX 操作が成立。仮想画面への移動に起因するフォーカス変化を避けられる仮説。SCK/AX と別に、Canvas の汎用入力と純正からの接続は未検証。 |
| 3 WindowServer / Space | 仮想ディスプレイがすでに別の current Space を持つか読み戻し | Chrome 試験中にメイン 1、仮想 76、両方とも各表示の current、`separate:true`。別の current Space の存在だけでは B への入力経路を作らない。強制的な Space 切替は未実施。前の試験では表示間移動で A が実際に blur したため、同じ移動を再試験しない。 |
| 4 入力メソッド | InputMethodKit のヘッダーとロード済み型のクライアント入口を確認 | IMKInputController は入力セッションごとに渡された client を持ち、列挙から非キーの窓 ID で任意の client を取得できる入口は見つからず。自作 IME のインストール・古い client の再利用は試しておらず、原理的な否定ではない。 |
| 5 仮想キーボード | 合成 HID キーボードを `IOHIDUserDeviceCreate` で作成するだけ | `nil`。レポートは一切送信していない。権限・記述子・サービスのどれが失敗理由かは未特定。デバイス別フォーカスは未判定。この構成で打ち切り。 |
| 6 WindowServer の所有権 | SDK と実行中の SkyLight で外部の所有者移譲 API を探索 | `SLSGetWindowOwner` は存在、`SLSSetWindowOwner` と `SLSTransferWindow` は解決不可。所有権変更は実行していない。別名や内部実装まで存在しないとはいえない。 |
| 7 外部アクティベーション制御 | 現行シンボルを確認し、[従来の読み戻し対照](CHROME-ACTIVATION.md)を再利用 | `SLPSSetProcessProperty` は解決不可。`SLSSetPreventsActivation`、`SLSSetAvoidsActivation` の存在のみ確認、外部 Chrome のポリシー変更に使える署名・対象は未判定。既報の外部 LaunchServices 書き込みは成功値でも `Foreground` のまま。現時点では追加で推測書き込みをしない。 |

純正 Skydive / Codex Computer Use の検証は VM で行わない。ユーザーが実機で試し、結果を別に記録する。ここでの結果はすべて自作ハーネス・合成入力。

隔離 VM の `research/ai-workspace` で、`run.sh` と同じヘルパーをビルドして実行する。3 回ごとの試験で、途中打ち切りを含めた [生ログ](evidence/same-instance.tar.gz) を保存した。

```sh
python3 same_probe.py .work/same-repro-fixture fixture --isolated-synthetic-vm
python3 same_probe.py .work/same-repro-mouse mouse --isolated-synthetic-vm
python3 same_probe.py .work/same-repro-ax ax --isolated-synthetic-vm
```
