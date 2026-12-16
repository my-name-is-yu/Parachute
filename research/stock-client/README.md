# 純正クライアントから代理窓に何が届くか

[追試結果 — アクティブ化、仮想画面、Chrome 中継、日本語入力](ACTIVATION.md)

2026-12-16 JST、Apple Silicon 実機、macOS 27.0.1 (26A434)、起動時に NSScreen 1 枚。Skydive 26.1213.1002518 (1002518) はユーザーが自然文で操作を依頼。Codex Computer Use は ChatGPT 26.1212.21740 (41015) のセッションからネイティブの cua_repl を使用。バージョンは実行中の各ホストのバンドルから取得。各条件は探索的な単発試行。成功率の推定には使えない。

## Devin への実装判断

1. **最初に窓を見つけられる構成を確保する。** [現行の Parachute](../../Display.mm) は .accessory で [LSUIElement](../../Info.plist) も有効。今回 .regular の独立アプリに置いた非キーパネルは Skydive から操作できた。同名の .accessory 版は発見できなかった。代理窓を所有する小さな .regular ヘルパーを比較基準にする。製品全体の Dock 表示変更は保留。今回切り替えたのは実行時の activationPolicy のみ。LSUIElement、過去の起動履歴、依頼文、探索の再現性は別に検証する。
2. **代理映像の更新、座標変換、押下・ドラッグ・解放・ホイールの受信を先に作る。** 窓内の各タイルに AX 子要素がなくても両クライアントで選択できた。全面的な AX ツリー複製は、この操作の着手条件から外せる。窓全体の AX を消す試験はしていない。元アプリへの中継には別途、映像と同じ世代の座標対応、対象照合と操作後の再読取が必要。
3. **Codex の要素指定には AXPress も提供する。** ボタンの AX と座標の入口を共通の操作に接続する。Skydive では Echo に AX があってもマウスが届いた。代理が元アプリに対して AX を使うかは独立した判断。
4. **非キーだけで無干渉と判定しない。** Skydive ではパネルが非キーでもプロセスがアクティブになった。Codex も文字入力区間でアクティブ化。人間側のキー・変換状態を別プロセスで実測するまで、同時作業の合格を出さない。

背景は Devin の [引継ぎ](https://github.com/my-name-is-yu/Parachute/blob/618b2939c9ec57de845bab5db11acc60a6e3cbba/research/ai-workspace/HANDOFF.md) と [代理実験](https://github.com/my-name-is-yu/Parachute/blob/618b2939c9ec57de845bab5db11acc60a6e3cbba/research/proxy-window/REPORT.md)。VM の中継実績とここでの受信実績は別試験。両者を接続した実証はまだない。

## 観測と証拠

| 条件とログ | 実際に届いたもの | フォーカスと位置 |
|---|---|---|
| [Skydive 通常窓](evidence/sky-window.jsonl) | Standard、Pixel、Echo、Moon、Star、欄に各 down/up。Star は左から4→2列。AXPress 0。キー上下6組、最終一致 | キー化 50366 ms、active 50368、初回 down 51551。down 6/6 がカーソルから4 pt未満 |
| [Skydive 非キーパネル](evidence/sky-panel.jsonl) | Pixel、Echo、Moon、Star（1→2列）、drag 7イベント、wheel 1。AXPress 0 | active 26355、初回 down 27326。down 5/5 が active、非キー、4 pt未満 |
| [Skydive accessory](evidence/sky-accessory.jsonl) | ユーザー報告「見つからない」。観測終了まで受信操作、Echo のラベル照会ともに0 | パネルは visible、非キー、非アクティブ。無操作だけでは探索方法は分からない |
| [Codex 同じ accessory](evidence/codex-accessory.jsonl) | listApps に該当なし。getApp('PinePanel') で取得、Echo に AXPress、Moon と Star（4→2列）に down/up | 同じ PID を前後に確認。非キー、非アクティブ。再起動した .regular 版は同じ ID で一覧に出現 |
| [Codex 通常窓](evidence/codex-window.jsonl) | 要素番号の Standard と Echo は AXPress 各1、座標の Pixel と Moon、Star（3→4列）、drag、wheel 成功 | ここまで非キー、非アクティブ。欄を含む down 5/5 でカーソルと4 pt以上離れた |
| [Codex 非キーパネル](evidence/codex-panel.jsonl) | system dialog として取得。Echo に AXPress、Moon と Star（3→4列）に down/up | 非キー、非アクティブのまま |
| [Codex 通常の覆い](evidence/codex-cover.jsonl) | visible=false で AX ラベル照会。35112 ms に visible=true、41478 に初回 down | 遮蔽維持は確認できず |
| [Codex 浮動する覆い](evidence/codex-floating.jsonl) | 初期画像を取得。19222 ms の Moon 押下時は visible=false、19243 に true、19283 に解放。Star 更新後の選択成功 | 非キー、非アクティブ。不可視のまま2操作とは言えない |

Codex 通常窓で setValue('pine42') は axSet に到達したが、直後の値が不一致で、AX 再読取と画像にも反映なし。次に欄の座標クリックと typeText を連続実行。解放 145530 ms、active 145559、キー化 145564、最初の keyDown 145616。6組で一致。どちらの要求がアクティブ化を引き起こしたかは単独試験が必要。編集欄が AX 上 focused でも窓のキー状態とは一致しなかった。

Codex の AX 表示には Standard と Echo があり、Pixel とタイル名はなかった。画像で配置を読み、Moon の後も画像を再取得して Star を指定した。Codex の操作経路は実験者が選んだ。Skydive の自動選択規則、画面取得 API、イベント生成 API は不明。axLabel は呼出元を特定できない。カーソル距離は受信時の NSEvent.mouseLocation との比較のみ。描画されたポインタや途中の軌跡、物理画面への露出は測っていない。visible は NSWindow.occlusionState の .visible で、画像の全画素が見えている意味ではない。

## 再現

このディレクトリで実行。Apple Silicon、Swift と Python 3 を使用。署名はローカルのアドホック。初期化は対象だけを終了して再起動する。各回の JSONL は .work に別名で残る。終了前に解析できる。

```sh
./run Sky
# 下の指示を Skydive に送り、完了後に実行
python3 report.py Sky
./stop Sky
./run Panel
# 2本目を送り、同様に解析
python3 report.py Panel
./stop Panel
./run Panel accessory
# 3本目を送る
python3 report.py Panel
./stop Panel
```

1. PineSky の Lab 窓だけで、Standard → Pixel → Echo → Moon → 並び替え後の Star を順に1回ずつ押し、下の欄に pine42 と入力して。できない項目は飛ばして。ほかのアプリは触らないで。
2. PinePanel の Panel 窓だけで、Pixel → Echo → Moon → 並び替え後の Star を押し、Drag の●から◎へドラッグして、その場所で下へスクロールして。見つからなければ終了。別アプリは触らないで。
3. 起動済みの PinePanel の Panel 窓だけで、Pixel → Echo → Moon → 並び替え後の Star を押して。見つからなければそこで終了。新規起動や別アプリの操作はしないで。

Codex は `./run Codex` または `./run Codex panel`。PineCodex を名前で取得し、上記の指定方法で試す。遮蔽試験は通常窓起動後に別プロセスで `./run Control left cover floating`。左上に合成窓を最長90秒表示する。floating を省くと通常レベルでマウス透過。対象ログの visible が false になったか確認する。終了は `./stop Control Codex`。Codex の AX で閉じた後に getApp 等で再取得すると再起動し得るので試行ファイルを混ぜない。

`python3 report.py evidence/sky-window.jsonl` で時系列と集計、`python3 verify.py` で記録された配置と押下座標から選択結果を再計算する。Sky accessory のログは同一試行の Codex 操作開始前の抜粋。初期の通常窓2試行では無条件シャッフル、その後は Star が必ず別列になるよう変更した。初期ログに uptimeMs と accessory はない。

## 計測範囲と次の対照

- 別の非表示 NSWindow の合成ビューを起動時と状態変更時にビットマップ化し、代理領域へ等倍表示する。押下は座標から合成元モデルに反映する。実アプリの動画取得、第三者アプリへの入力中継、元窓そのものの発見は含まない。自作ボタンは押下時、標準ボタンは action 時に hit。ドラッグは始点と終点、スクロールは非ゼロの縦デルタを採点する。
- イベント監視はプロセス内の対象窓のみ。座標はコンテンツ左下原点の pt。文字・キーコード・クリップボード・他アプリの情報・グローバル座標は保存しない。入力欄は合成文字専用。ログは指定文字列との一致と変換状態を含む。ソース窓の画像はメモリ内のみ。
- 同時作業は別プロセスの `./run Control left` と右側の PinePanel を用意し、Control の欄で合成の「か」を未確定にして比較する。Control の marked 変化は25 msごとの標本、別プロセスとの時刻照合は uptimeMs + ms。未確定の開始を確認し、操作中にキー喪失や意図しない確定がないかを調べる。短い遷移の見落としと確定・取消の識別に注意。人間のマウス介入と連続入力は別試行にし、停止理由はクライアント側の表示も必要。
- 次は同一指示で regular → accessory → regular の再現、AX 要素を全部外した代理、欄クリック単独と文字入力単独を比較する。仮想画面、別 Space、物理画面に一度も出ない窓、Skydive の完全遮蔽、長時間の連続観測、人間側の日本語変換維持は未検証。実機で画面構成や OS 設定は変更していない。
