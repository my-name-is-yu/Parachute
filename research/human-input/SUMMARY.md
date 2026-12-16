# 人間と AI の同時操作 — 調査まとめ

**結論：人間に実カーソルを残す P を標準にし、Skydive 相当の S は互換経路として残す。** VM では、人間起点の Chrome 選択・hover・pointer capture と Chrome／TextEdit のスクロールは、P で観測できた軌跡が単独時と同等。S は人間側のウィンドウ外へ warp するたびに Chrome の追跡が乱れ、同一ディスプレイ内でも起きた。復元を速めても解消せず、同じ macOS GUI セッション内に独立したネイティブポインタを二つ作れたわけではない。

| 操作 | 人間はネイティブ、AI は対象指定 | アプリ内・意味ベースの代替 | 実カーソル譲渡 |
|---|---|---|---|
| 選択・hover・捕捉 | P の Chrome イベント列は単独と一致。TextEdit の選択とスクロールは AX の途中サンプルが一致 | CSS hover とネイティブ tooltip は別。AX は個々の入力イベントを記録しない | 途切れない hover には **warp を送らない** |
| 人間起点のアプリ間 DnD | Finder → Chrome／TextEdit は H/P/S で各 **3/3** 完了。P はカーソル変位なし。Finder／TextEdit の内部軌跡までは未確認 | TextEdit の AX はパス挿入を確認（ファイル内容の取り込みではない） | 人間は実カーソルを保持 |
| AI 起点のアプリ間 DnD | Phase 19 の所有 proxy は LLDB なしで、Chrome の正確なドロップと TextEdit のパス挿入が単独・人間 hover 同時とも各 **3/3**。Finder は窓特定 **9/9**、no-warp の正確なコピーは各 **0/3** | CDP、AX 書き込み、直接コピーは OS drag とは別 | 単独 native は Chrome／TextEdit 各 **3/3**、Finder **1/3** |
| メニュー | Chrome のコンテキストメニューは対象指定で **3/3** 開いた。項目選択とシステムメニューは未検証 | 検証済み AX action がある場合のみ意味ベースで実行 | 未対応メニューは境界で譲渡 |
| スクロール・ウィンドウ移動 | 実デバイスの慣性・加速・ウィンドウ追従は未検証 | 注入可能な fixture の phase/momentum 配送、AX による最終位置の読戻しは実証 | システム所有ジェスチャにはネイティブを優先 |

**OSS の選択肢：** 第一候補は人間のネイティブ入力を維持し、AI は warp しない協調 proxy、CDP、または結果を読戻せる対象指定操作を使う。OS がカーソルを必要とする操作は人間のボタン解放後まで待つ。両者に任意のネイティブ操作が同時に必要なら、別 GUI セッション／VM を比較基準とする。hardening の解除・SIP/AMFI 無効化・stock Skydive の停止経路変更を前提にしない。

**同時ドラッグの制約（Phase 20）：** 所有する二つの PID は同時に OS ドラッグを追跡し、両方の正確なドロップは **2/3**。ログインセッション全体で一つに限定されるわけではない。AI セッション確立後に始めた人間の Chrome 選択／OS ドラッグは、PID 指定のイベントタップに届いた最初の押下が DOM に現れず、ともに **0/3**。セッションなしの AI 論理押下ではともに **3/3**。人間が先なら選択は **3/3** 継続したが今回の AI ドロップは **0/3**、二つの OS ドロップがともに正確だったのは **1/3**。AI の開始を人間の解放まで待つ方法は別枠（直列化）。Finder は受け側と解放を追加確認しても native の正確なコピーは **1/3**。

**最初の押下が消える区間（Phase 21）：** AI の OS ドラッグ開始後でも、未改造 Chrome のプロセス内で AppKit のウィンドウ処理が最初の押下を記録した（3/3）。その後 DOM には押下もドラッグも届かなかった（0/11、単独時は 11/11）。別の所有 AppKit アプリでは、AI のドロップ先かどうかにかかわらず、押下がデキュー・ディスパッチ・ビューまで到達（各 3/3）。Chrome 内の AppKit ウィンドウ処理から DOM までのどこで止まるかは未特定。AI の送信元と TextEdit を別ディスプレイに置いても Chrome の選択は 0/3（AI は 2/3）。AI を論理ドラッグのまま進めて人間の解放後に OS セッションを始めると、選択は 3/3 だが AI の挿入は 0/3。この方法は OS ドラッグの直列化であり、同時操作の成功には含めない。

**Finder（Phase 21）：** Finder を前面にしても、意図した一覧への native ドラッグはコピー通知 3/3、正確なファイル書き込み 0/3。FSEvents の監視範囲内に同名・重複名の作成は観測されず、書き込み先は特定できなかった。native の対照が成立していないため no-warp の再計測は未実施。

**AppKit 内の境界（Phase 22）：** 同じ座標に揃えた非 hardened Chromium スナップショットでも、AI が先に OS ドラッグを始めると、最初の押下は AppKit の `-[NSWindow sendEvent:]` に入るが `RenderWidgetHostViewCocoa mouseDown:` に届かない（3/3）。単独時はビューと DOM まで届き選択 3/3、重複時は選択 0/3。AppKit の内部条件と参照する共有状態は未特定。Finder の root `fs_usage` は対照ファイルの書き込みを記録したが、合成ペイロードは Finder によるソースのメタデータ照会だけで、コピーを観測できなかった。前面・中央の各 native 対照とも 0/3。no-warp の再計測は未実施。

**別プロセス（Phase 22）：** AI の OS ドラッグを別の所有 AppKit プロセスから開始しても、Chrome の選択は 0/3、TextEdit への挿入は単独・重複とも 3/3。人間の押下中に AI の入力供給だけを止めても選択・挿入とも 0/3。OS セッション自体の中断・再開は未検証。

**最初のクリックの受理条件（Phase 23）：** Chromium の override から AppKit 本体の NSWindow sendEvent: に進んでいた。AI が先にドラッグしていても hit-test は Chromium のビューを返したが、AppKit の view:acceptsFirstMouseEvent:initialKeyWindow: は false（3/3）で、ビューに押下が届かなかった。詳細トレースの各 1 回では、単独時に内部の _isKeyWindow が true、重複時に _isKeyWindow と _hostWindowIsKey がともに false。重複時にも対象・初期・公開 API の現在の key window の番号は一致した。使い捨てスナップショット内だけで受理結果を true にすると、正確な選択は 0/3 から 3/3 に戻った（単独 3/3）。ドラッグによって内部の key-window 判定が変わる理由は未特定。この変更は診断専用で、配布する proxy の回避策ではない。

**Finder（Phase 23）：** Finder→Finder は 2/3、TextEdit のファイルアイコン→Finder は 1/3 で正確なコピーを確認した。VM で一律にコピー不能ではないが、native の対照は再現性基準の 3/3 に届かなかった。no-warp の再計測は見送り、実機で再試験する。

**回避の比較（Phase 23）：** drag 登録・NSApp/NSWindow の override・ローカル capture を持つ所有 AppKit peer では、単独・AI-first とも最初の押下はビューまで 3/3 届いた。未改造 Chrome に人間の押下直前に activation を要求しても選択は 0/3（単独 3/3、activation なしの重複 0/3）。いずれの重複条件でも AI の挿入と双方の次クリックは 3/3。連続する二つのジェスチャーを維持する回避策は未確認。

**key 状態が変わる時点（Phase 24）：** Chromium は AI のドラッグセッション作成から 16–48 ms 後、最初の AI ドラッグ点を取り込む 97–125 ms 前に `resignKeyWindow` を実行した（3/3）。`NSWindowDidResignKeyNotification` で非 key になったが、アプリは active のままで公開 API の key window も同じ窓を指していた。後続の人間の押下時に内部の二つの判定はともに false。SkyLight の接続通知は四種とも登録できたが、コールバックは得られず、WindowServer 側の通知と送信元は未特定。

**プロセス外からの回避（Phase 24）：** 未改造 Chrome の選択は単独 3/3。同時操作では非アクティブ化パネル、送信元パネルのレベル、キャンセル時のアニメーション、stack formation、セッション開始直後の SLPS 復帰要求、アクティブ化禁止の proxy、key/main になれない送信元パネルの各条件で選択 0/3。各条件で AI の正確な TextEdit 挿入と双方の次クリックは 3/3。回避成功なし。システムのドラッグ画像ウィンドウ自体の設定と SkyLight の no-key タグ・接続プロパティは未検証。

**未解決：** 他の OS ビルド・配布署名、Finder と二重 OS ドラッグの再現性、実機のトラックパッド／マウス、Retina とディスプレイ境界、IME と tooltip の連続性、stock Skydive との共存。実機では純正 Skydive を観察するだけで、停止経路には触れない。[比較・再現](COMPARISON.md) · [設計](ARCHITECTURE.md) · [実機チェックリスト](REAL-MAC-CHECKLIST.md)
