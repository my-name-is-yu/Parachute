# macOS 上で、既存のウィンドウだけに作業を引き渡せるか

## 結論

**追試：Chrome 154 も、起動済みの同じ Chrome PID の既存 B を動かさずに操作できた。** 使い捨てプロファイルの通常起動後に `AXEnhancedUserInterface` を要求し、約 2 秒後に Web AX ツリーが現れた。A への HID 合成入力中に B のクリック・本文入力・スクロールが 3/3 合格。純正 Skydive がこの経路を使うこと、普段のログイン済みページや物理入力との共存は未検証。仮想画面への移動と座標クリックは、同じ Chrome PID ではフォーカスを奪ったため既定経路にしない。詳しくは後述の Chrome 追試と [結果表](RESULTS.md#chrome-154-同一-pid-追試)。

**表示を移さずに同時操作できる経路がある。ただし、今回最も確実なのは「キーボード・マウスをもう一組作る」経路ではなく、既存ウィンドウのアクセシビリティ要素に意味のある操作を送る経路。** AppKit の B に対するボタン、スクロール位置、140 字の AX 操作は、A がキーのまま、同じ PID でも別 PID でも連続で実測合格した。入力は「文字列を設定」であって「キーや IME を送った」ことではない。PID 宛て実キーイベントは別 PID では B に届く条件があるが、同じ PID ではキーウィンドウ A に混入した。ポインタが動かなかったことは、誤配送のなかったことを意味しない。

1. **OS 上の自作プログラム:** AX が十分な対象なら、画面や Space を変えずに始められる。全画面・仮想画面は視界からの退避・撮影・プレビューの選択肢であって、入力分離そのものではない。
2. **純正 Skydive:** 今回の VM では未ログインのため実行せず。純正が直接送る入力で同時合格するとは言えない。補助パネルの AX 操作が元ウィンドウに届くことは別のクライアントで実測できたが、Skydive が AX を選ぶか、別手段に委譲できるかは未確認。
3. **事前判定:** 既知のアプリ・役割・操作の組み合わせに限定し、対象ウィンドウと AX 要素が厳密に照合でき、アクションが有効な場合だけ実行できる。AX 権限・要素・書き込み可否だけでは一般的な「干渉しない」の保証にならない。未校正の Chrome/Electron、IME、ショートカット、Canvas 等は最初の入力を送らず引き取りを求める。

## 環境と計測

| 項目 | 実測 |
|---|---|
| OS/CPU | macOS 26.6.2、25G83、arm64 Apple M4 Pro (Virtual)、機種 VirtualMac2,1。実機ではない |
| GUI | /dev/console は devin、UID 501 の launchctl ドメインは Aqua、NSWindow と対象アプリの可視表示あり |
| 画面 | NSScreen 1 枚、原点 (0,0)・1600×1200pt。system_profiler SPDisplaysDataType は表示詳細を返さず |
| 権限 | 実行した probe から AX 信頼、CG イベント投稿、リスン（Input Monitoring）、スクリーン収録のプリフライトが全て true。[記録](evidence/sequence/permissions.json)。設定変更なし。別のバイナリ・実行元の Skydive や Codex に権限があるという意味ではない |
| アプリ | Chrome 154.0.8037.93、Safari 26.6.2。ChatGPT と Codex のアプリは VM の /Applications と /System/Applications に設置されていなかった。ChatGPT 公開 DMG の取得・読み取り専用マウント・署名検証・取り外しは成功（1.2026.183、arm64、最小 OS 14.0）。インストールや対象プランのログインは行っていない |
| 人間役 | 物理入力ではなくタグ付きの合成 HID。A に `a` 28 回、次に 20 回のマウス移動、最後に約 0.6 秒静止。入力役なしのアプリ内直接書き込みとは異なる。日本語 IME は未計測 |

AI 役なしの対照、操作単独、連続実行で毎回 B のウィンドウ・A の入力を作り直した。A/B と送信役、外部観測の生データは同じ `CLOCK_UPTIME_RAW` のナノ秒値で結合できる。アプリ内部: ウィンドウの実受信（タグ、イベント種別）、UI の値・増分・位置、キー/first responder。外部: NSWorkspace 前面 PID、CGEvent のシステムポインタ座標、可視 CGWindowList の A/B の相対位置。A のキーウィンドウと NSWorkspace 前面 PID は別指標。生データにはテスト文字以外、キー文字や他ウィンドウ名を記録しない。

外部ポーリングの要求間隔は 5ms、実間隔は各試行の `max_poll_gap_ms` に記録した。アプリ側状態も 5ms タイマーと UI 変更通知で測定。サンプル間の一瞬の前面化・離脱や、他のウィンドウ同士の順序変更は見逃し得る。最大時間は異常サンプル開始から回復まで（回復がなければ最後のサンプルまで）の長さで、OS の真の継続時間ではない。0ms は連続の無干渉保証ではなく観測下限。「静止後」は結果を別記し、同時合格に含めない。

Devin 自身の画面操作も経路で区別した。マウス移動アクションを 1024×768 座標系の (144,320) に送ると、外部 CG ポインタは 1600×1200 座標の (225,500) に変化（開始時 (217,501)）。操作後 6 秒でも同じ位置。したがって VM の Devin デスクトップのマウス経路は純粋な裏側の入力ではない。これを Skydive 自身、AX ツール、CDP の実装の証拠にはしない。全自動の採点中はその画面操作を使っていない。

内容の完全一致、増分 1、AX スクロールの期待差 212.5pt（AppKit の 1pt 量子化を考慮し ±0.5pt）、イベント方式の期待差 120pt（±0.5pt）、A の文字欠落/混入・誤操作なし、A のフォーカス・前面・順序・ポインタ異常なし、B の UI 変化と人間役の活動区間が重なる場合だけ合格。scroll は AXScrollBar の正規化値設定であり、マウスホイールや OS のスクロールジェスチャとは区別した。AX と PID の scroll の入力要求はそれぞれ相対位置とピクセル量であるため、各期待結果で評価した。

## 操作別の結果と証拠

すべて [結果一覧](RESULTS.md) に記載。同じラベルの試行数・途中で停止した試行は区別した。JSONL の採点原本と生トレースの取り出し方は [evidence/README.md](evidence/README.md)。アプリと OS は特記がなければ上記の AppKit / 25G83。

- **直接 AX:** A のキー状態は保ったまま B の AXButton の `AXPress`、AXScrollBar の `AXValue`、AXTextField の `AXValue` が成功。B の値設定に物理キー/クリックの受信は必要なかった。
- **再現性:** 最終ガード付きの連続試行は直接 AX、リレー→AX ともに同一 PID 3/3、別 PID 3/3。計 12/12。前面・順序、ポインタ、A のフォーカスの観測された最大異常時間は 0ms。12 試行で最大のサンプル間隔は 33.437ms。
- **公開 PID・同一 PID:** 直接 B へ送るつもりの Unicode キーイベント 140 件が A のキー入力に混入し、A の合成入力 28 文字が失われない場合にも A が 168 文字になる。同じ PID に届けることと、特定ウィンドウに届けることは別。位置・クリック状態に加えて公開の window-under-pointer フィールドを 2 個足しても、今回のクリック/ホイールは改善しなかった。テキストにはそのマウス用フィールドを付けていない。
- **反証の狙い:** 同じ送信コードを別 PID の B に向けると値は 140 字になっているので、「Unicode イベントが VM で無効」や「検証の B フィールドが非前面では文字を書けない」という説明とは合わない。同じ PID では送信タグを実際に A が受けた。ウィンドウ内のより詳しい OS の配信ルールは未検証。
- **人間役の段階:** 直接 AX は A の HID マウス移動中も同一・別 PID それぞれ 2/2 同時合格。A 停止後も各 1/1 で B の 3 操作は成功したが、合格表では同時とは数えない。奪って戻す経路は成功扱いにしていない。
- **ウィンドウ特定と AX 判定:** 再現コードは自分でビルドした fixture を実行ファイルのパス・PID・CGWindowID で限定し、そのプロセスの B の AX ロールとラベル、アクションまたは書き込み可否を確認する。`.work/probe agent classify B_PID B_WID text 0 0` は送信せず能力だけを判定し、未知の操作は拒否する。AX 不可時に通常の HID に落とさない。プロダクションなら AXWindow と CGWindowID の一意な照合、見つかった対象の発行時再検証・同一世代の観測・破壊的操作の確認を増やす。

## 非公開経路と、既存 OSS からの切り分け

**公開仕様:** [AppKit keyWindow](https://developer.apple.com/documentation/appkit/nsapplication/keywindow)、[AXUIElementPerformAction](https://developer.apple.com/documentation/applicationservices/axuielementperformaction(_:_:))、[CGEvent.postToPid](https://developer.apple.com/documentation/coregraphics/cgevent/posttopid(_:))、[SCWindow.isActive](https://developer.apple.com/documentation/screencapturekit/scwindow/isactive)。SDK の CGEvent.h は CGEventPostToPid をプロセスのイベントストリームへ投稿する API とする。ウィンドウ指定や、アプリ内での受理を保証していない。SCWindow.isActive と isOnScreen は別で、撮影の鮮度はプロパティでなく時計画素から評価した。

**OSS 作者の報告とコード（今回の AppKit 実測とは別）:**

- [cua-driver の記事](https://github.com/trycua/cua/blob/c41cbc0c629bcf7eafea959a6ed4919b9717eecf/blog/inside-macos-window-internals.md) は AppKit 状態と WindowServer の前面化を分け、Chromium の初回クリックと認証・ウィンドウ位置の違い、リモート AX observer を挙げる。[同コミットの mouse.rs / keyboard.rs / skylight.rs](https://github.com/trycua/cua/tree/c41cbc0c629bcf7eafea959a6ed4919b9717eecf/libs/cua-driver/rust/crates/platform-macos/src/input) では、window-local 座標と複数フィールド、限定した前面化なしのフォーカス記録、マウスとキーボードで異なるルートがある。SkyLight がない場合に PID 宛て公開 API に落ちる分岐は、グローバル HID ではない。一方、別の明示的な foreground/HID 経路が実装されているので、cua-driver 全体を常に非干渉とは言えない。記事中の Chromium ゲート仮説やプライマークリックの効果は未再現。
- [yabai の window_manager.c](https://github.com/koekeishiya/yabai/blob/b96339d1f8c2bbb45387154da830e96c987a116c/src/window_manager.c#L1298) の `window_manager_focus_window_without_raise` は同一 PSN の切替に defocus/focus レコードと待ち時間を使うが、現行コードはその後 `_SLPSSetFrontProcessWithOptions` と make-key を呼ぶ。したがって名前だけから「前面プロセスも変えない」とは言えない。
- [Agent Screen](https://github.com/Fanzzzd/agent-screen/tree/9d5c78ae8f7386f6ba389ad78f81d2f59505edf8/apps/macos/src/mac/real_input) のネイティブ入力には HIDEventTap へ送る物理系経路がある。[SpaceO](https://github.com/ParthJadhav/SpaceO/tree/163798f3d4e2daa42b6f8769f7a4ae79dd2af706/Sources) の CGVirtualDisplay の寿命管理、WindowMovement の AXPosition、Capture の desktopIndependentWindow は入力分離と独立した構成要素。[Yomado の InputLease](https://github.com/chekusu/yomado/blob/c999c76d6ef3c1fb27e70c7cc44601aeea47d611/app/InputLease.m) は同意、期限、正常終了後の前面/ポインタ復帰を分ける。復帰可能と同時操作可能は違う。リポジトリのコードを確認したもので、個々の OSS の実行は未検証。

**実験した追加の組み合わせ:** `SkyLight.swift` は別バイナリで、このビルドでのシンボルを確認する。素の SLEventPostToPid、マウスのウィンドウ番号＋ウィンドウ内座標、B だけに送る focus/make-key を別行にして、A に defocus を送らず `SLPSSetFrontProcessWithOptions` も呼ばない。3 個のレコードの戻り値は 0 でも、A のフォーカスは保たれ、同一 PID の B では全操作が失敗した。別 PID の B では focus なしでも非キー・非前面の NSTextView が 140 件を受信したので、別 PID でのキー成功はこの SPI に依存しなかった。クリック・ホイールは今回の組み合わせで成功しなかった。Chromium 用の認証エンベロープ、プライマーや OSS 全体は未再現。受信先のログと実 UI 変化で判定する。PSN の取得やシンボル解決に失敗した場合はそこで止める。SIP/TCC の無効化、他アプリの書換え、権限の回避はしていない。

**Chrome 154 の対照:** A を別 PID の AppKit で前面に置くと、使い捨て Chrome の B では AXToolbar は見えたが WebArea / Web Button は見えなかった。`AXManualAccessibility` の設定は `-25205`（attribute unsupported）。[既定起動の記録](evidence/browser/chrome-ax.jsonl)。起動時に `--force-renderer-accessibility` だけを加えると WebArea が初めから見え、Web 本文の試験ボタンで AXPress の初回・2 回目とも増分が反映され、AXValue で 140 字完全一致。前面 PID は操作前後とも A。[フラグありの記録](evidence/browser-forced/chrome-ax.jsonl)。これは起動時の AX 環境が結果を変え得る実例で、標準起動の既存 Chrome を途中から有効化する方法、純正 AI が AX を使う証明、同一 Chrome PID の分離、操作中のポインタ無干渉の証明ではない。ブラウザの試行は各 1、通常プロファイルは不使用、ツールバーは存在確認だけ。

## 撮影と移動

ScreenCaptureKit の `desktopIndependentWindow` で 260ms 以上離した短い連続スナップショットを比較した。時計ラベルだけを固定サイズに描き直して SHA256 を計算。ハッシュの異なりは短時間の鮮度の証拠で、長時間の連続ストリームや遅延保証ではない。

| 状態 | 鮮度（異なる時計画素 / 試行枚数） | 証拠 |
|---|---:|---|
| B 前面 | 3/3 | [前面](evidence/capture-final/front.jsonl) |
| A 前面、B は可視 | 3/3 | [背景](evidence/capture-final/behind-visible.jsonl) |
| 別ウィンドウが B の全枠を覆う | 3/3 | [撮影](evidence/capture-final/fully-occluded.jsonl)・[覆いの枠](evidence/capture-final/cover.jsonl) |
| 最小化（isOnScreen=false、isActive=false） | 3/3 | [AX 問い合わせから独立させた再試行](evidence/capture-retry/minimized.jsonl) |
| 仮想ディスプレイの B | 3/3 | [仮想画面](evidence/capture-final/virtual-window.jsonl) |
| 元の位置に戻した B | 3/3 | [復元後](evidence/capture-final/after-restore.jsonl) |
| 別 Space | 未計測 | [手動再実行](README.md) |

Parachute と同じ CGVirtualDisplay 系で 1280×720 の拡張画面を作成した。AXPosition で同一 B（wid 1687）を (422,410)→(-1180,100)→(422,410) と移動し、撮影座標と [B の試験下書き](evidence/capture-final/B.jsonl) を照合。移動中の [外部サンプル](evidence/capture-final/observer.jsonl) 332 点で A が前面、A/B の順序とポインタ (217,501) が不変。移動後に位置を復元し、[仮想画面を解放](evidence/capture-final/environment-after-teardown.jsonl)（初期の 1 枚へ）。これは AppKit の試験下書きの保存結果であって、通常 Chrome のタブやログイン状態、Space の移動、仮想画面上での並行入力の実証ではない。

初回は CLI の AppKit/CGS 初期化不足で撮影できなかった。最小化の [先行試行](evidence/capture-final/minimized.jsonl) では収録前の AX ウィンドウ探索が拒否され、撮影可否は判定不能だった。再試行は試験プロセスのパス、SCWindow のオーナー PID、wid で照合し、AX 探索を経ずに撮影。再試行途中に 4 秒の期限に達した回も残した。待ち時間上限を 8 秒にした最終回ではすべての撮影条件が完走した。

## 純正 AI をブラックボックスとしてどう扱うか

[公式ヘルプ](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac) は対応アカウント・macOS 側の権限・Take over / Stop を案内するが、内部のクリック API やウィンドウへの入力委譲を証明しない。過去の別 Mac の試行は仮想画面上での作業自体が可能だった報告と、システムカーソル・前面化が残った報告。即時復帰が妨げた要因はポインタとフォーカスを同時変更したため未確定。この VM での Devin マウス操作の結果はその独立な再現ではない。

**環境側の工夫:** まず別画面へ移さない。A を触らないよう明確に命名した B、AX 要素で意図を露出した B、別画面、非アクティブな操作パネルの順に一条件ずつ比較する。 `Relay.swift` の試作は非アクティブ NSPanel に意味のある三つのボタンを出し、AX クライアントからパネルへ操作を送り、パネルが既存 B へ AX を中継する。パネルはウィンドウのコピーではない。Skydive が名前で操作してくれれば A を奪わない候補になる一方、外側で純正が座標をクリックすれば、内側が独立していても外側のポインタ干渉は残る。描画だけのプレビューを別にし、操作パネルは操作能力に合わせる。実データを AI 側へ渡さずに区別できる [実機手順](README.md#実機で純正-skydive-を比較する) を用意した。

**まだ試していないもの:** Space や仮想画面を Skydive が追跡し続けるか、ポインタの見た目だけ非表示にしても入力が奪われないか、カーソルのアソシエーションだけを解除してクリック対象・人間の移動を保てるか、別 Space を cursor-less にできるか、CGS の接続プロパティの影響、Safari・Electron 固有の AX、Chromium の SkyLight による連続クリック、認証エンベロープ・Canvas、物理入力での日本語 IME、純正 Codex Computer Use。カーソルの非表示/関連付けは表示・ハードウェア入力・ヒットテストの別の変数で、成功は仮定しない。

| 範囲 | 判断 |
|---|---|
| 純正 Skydive のみ | この VM で未検証。別 VM/実機の「作業できる」報告から「人間と共存するときに安全」とは言えない |
| 純正 + 補助 | 見る経路と操作を分け、非アクティブな意味操作パネルを出せる。純正がその AX 経路を選ぶか、利用可能な委譲経路を提示できるかは未検証 |
| 自作エンジン | AppKit と試験用 Chrome の AX で、同一ログイン・同一 PID の既存 B を A の操作と分離。対象は限定的。まず AX。表示移動は必要条件にしない |
| 引き取り | AX で承認された操作でなければ前面化の前に止め、ユーザーに引き取りを求める。明示同意付きの時間貸与・復帰と完全同時動作は別モード |

**最有力案と反証実験:** 実機のいつもの Chrome で、同じ PID の A に継続して文章を打ちながら、B の既存ログイン済みタブで安全な試験フォームを用意する。B を動かさず、純正 Skydive に同じ指示を 3 回ずつ「直接 B」対「名前付き AX 操作を持つ補助パネル」に振り、UI 変化・A の既知入力・前面/キー/ポインタ・同時刻性を比較する。補助パネル自体が操作されない、または一度でも外側のフォーカス/ポインタを奪うなら、その条件では「補助アプリだけで純正を並行化できる」は反証される。内側の AX でも B の Web フォームに届かない場合は、純正に先立ち Chrome の AX 能力で候補が落ちる。

## Chrome 154 の追試：表示を移さず、通常起動後に Web AX を使う

対象は 25G83 の同じ VM。通常フラグで起動した隔離プロファイルの Chrome で、ローカルのテストページを開いた別々の既存ウィンドウ A/B を同じブラウザ PID に置いた。各試行は新しい隔離プロファイルだが、**試行中は対象をコピー・再起動せず、元の B に操作を送る**。AX ウィンドウを一意なタイトルで選び、PID と CGWindowID（同じ矩形の一意な照合）で確認した。

- **AX の有効化：** `AXEnhancedUserInterface=true` の設定は `-25208` を返すが読み返しは true、最終 3 試行では設定から 2.020–2.102 秒で B の WebArea を確認。1.5 秒の初回ポーリングではすべて見えず、観測窓を延長して判明した。[Chromium ソース](https://github.com/chromium/chromium/blob/main/chrome/browser/chrome_browser_application_mac.mm) の該当ハンドラは、約 2 秒の延期をスケジュールしてから親実装にも渡す。これは実測に整合するが、現行ソースと実行バイナリとの同一性を証明したものではない。何も設定しない延長対照は未出現、通常の observer 登録自体は status 0 でも WebArea は未出現、observer 後の `AXManualAccessibility` 再試行も `-25205` で未出現。
- **意味操作：** `AXPress` → `AXValue` → `AXScrollToVisible` で、B の増分 1、140 字完全一致、ページ下端 418pt に到達。A の合成 HID `a` 48 字が完全一致し、DOM のフォーカス・外部の前面 PID、ウィンドウの相対順とポインタに異常観測なし。B の UI 変化の観測はすべて入力時間帯内。スクリプトは 5ms の間隔を要求するが、最終 3 試行の最大サンプル間隔は 17.920ms。DOM イベントはページからのローカル HTTP 受信時刻なので輸送・スケジューリング遅延を含み、物理入力や Chromium 内部の first responder は直接見ていない。
- **テキスト意味論：** 起動フラグありの対照では AXValue が input、textarea、contenteditable に届き、模擬 controlled input の `input` リスナーが状態を更新した。実 React 実装・IME・ショートカットの保証ではない。`AXSelectedTextRange` と `AXSelectedText` は status 0 でも、対象の textarea/contenteditable への `#` 挿入なし。`AXConfirm` も status 0 でボタンは発火せず。`AXFocused` は A を奪わない試行だったが、B が実キーを受けられることは示さなかった。
- **同一 PID のキー振り分け：** 固定のキー `7` は public PID 経路で A に混入。B の window-under-pointer 2 フィールドと target PID を加えても A に混入。PID スコープの tail tap は human/agent タグのイベント両方を捕捉した（listen 52/2、rewrite 51/2、いずれもタップ無効化なし）。人間タグと無印はそのまま返し、AI タグのみ SkyLight の raw 51/91/92 を B に書き換えても A に混入。したがってこの配置のタップとフィールドでは解決せず、別段階のタップや合成フォーカスの実装全般が不可能とは言えない。短時間の key-window 切り替え、ViewBridge や Chromium renderer 内の再配送は未検証。
- **cua の現行クリックを分解：** [固定リビジョンの mouse.rs](https://github.com/trycua/cua/blob/c41cbc0c629bcf7eafea959a6ed4919b9717eecf/libs/cua-driver/rust/crates/platform-macos/src/input/mouse.rs) の `prepare_background_pixel_click` に従い、A への defocus を送らず、B に 0x0d focus record、50ms 待機、raw fields とローカル座標を付けた move → 画面外 primer → 本クリックを SkyLight PID へ送った。現行のこの経路どおり別の認証エンベロープや HID フォールバックは追加せず、表示用カーソルや cua の arbiter 自体は再現していない。全手順と focus record なしは各 1/1 B で発火したが、両方とも B がキーになって順序が変わり、A の入力は 6/48 と 4/48 で停止。ポインタ・前面アプリ PID はその時点で不変。primer を外した条件は B の発火 0/1、A は 5/48 で停止し、送出直後だけでは A 維持と誤判定する。実用ルートへは入れない。
- **仮想画面：** 表示作成後に配置を安定させる試験では、同じ wid と矩形を保ち、元の位置・サイズも 3/3 復元した。しかし A がキーの状態で B に AXPosition を送ると 3/3 B がキーになった。ガード切れ時、B の照合と期限は有効で、失敗は A フォーカス条件。ウィンドウの相対順・ポインタ・前面 PID が維持されたサンプルにも B キーが現れ、ページ側と合成 HID 役も A の離脱を検出。位置復元だけでは A のキーを復元せず。別の先行配置で A の継続入力を維持した 3 試行もあったが、B の照合・厳密な矩形復元で止まり合格していない。既定では移動要求時に直近 0.5 秒の HID 活動があれば移動前に引き取りを返し、入力がなくても安全だとは扱わない。

**純正の資料を追加照合：** [codex-computer-use-lab の解析](https://github.com/hqhq1025/codex-computer-use-lab/blob/15effbd7c7fdc95b1340da7af239017481ddd6a8/docs/20-last-window-input-dispatch-and-event-backend.md) は要素の AX 経路、座標・キーの per-PID 経路、表示カーソルの別ライフサイクルを分けている。soft-link 実装は公開 CG と SkyLight の実行時選択を静的には特定できない。[Issue #53861](https://github.com/openai/codex/issues/53861) の投稿者は物理入力の二重化を報告し、サービスのフォーカス制御名、複数のタップ、TextEdit 宛て tail listen-only tap ではキーが一回だけ観測されたことを記録している。これらは参考になるが、Codex のタップが同一 PID の特定ウィンドウにキーを送れる実証でも、Skydive が同じ経路を使う証明でもない。

## 追加の切り分け：表示、キーウィンドウ、操作の意味

[OpenAI の買収発表](https://openai.com/index/openai-acquires-software-applications-incorporated/) は Sky チームと Workflow／Shortcuts の系譜を説明している。実装の着想としては「OS 全体を騙す」より、対象が見る状態を別々に扱うと考えると試験を設計しやすい。今回も前面アプリ PID とポインタが変わらないまま、同じアプリ内のキーウィンドウ、キーの配送先、Web DOM のフォーカスが異なる結果になった。これは独立に測れるという証拠であり、純正の両コンポーネントが何を強制するか、OpenAI に特別な権限があるかを示すものではない。

### 仮想画面への移動

B の元の矩形は `[790,100,700,650]`。同じ macOS 25G83 VM で、(1) 仮想画面を先に用意して移動しない、(2) AXPosition で同一画面内を移動（仮想画面あり・なし）、(3) 同じ PID の Chrome B だけを仮想画面へ移す、(4) そのとき人間役を別 PID の AppKit に置く、を比較した。仮想画面は (1) の対照を除いて A が入力を始める前に作成・安定化させ、(2) と (3) の API と初期ウィンドウを揃えた。

- **到達した原因の範囲：** 仮想画面を既に用意しただけでは 3/3 で A に 48 字届いた。画面内の AXPosition 移動は仮想画面あり・なし両方 3/3 で 48 字。Chrome 同一 PID で別画面に AXPosition を送ったときだけ、3/3 で移動が反映されて B の AXFocusedWindow とページのフォーカスが現れ、A は 4～5 字で停止。NSWorkspace の前面 PID とポインタは不変。別 PID の AppKit A では 3/3 で 48 字を受信し、アプリ内部のキー状態は維持した（外部の AX 判定のみ短時間 false と出た試行あり）。同じ API の呼び出し自体や表示が増えたことだけでは、同一 PID 条件の継続的なキー離脱を説明できない。
- **表示構成を入力中に変える場合は別：** A の入力開始後に仮想画面を新設するだけでも最初の 3 試行中 2 回は安全ガードで停止した。B へのフォーカス移動は確認できず、表示変更時に観測が最大 464.290ms 停滞したので、短い焦点変更と問い合わせの一時不成立を区別できない。入力中の新設を無害とは判定しない。
- **位置だけを動かす仮説：** `CGSMoveWindow` と `SLSMoveWindow` を自分の接続 ID から呼び出した。いずれも 3/3 で status 0 だったが、Chrome B の WindowServer 上の位置は変わらなかった。同じ呼び出しで自分が所有するパネルは両シンボルで指定座標へ移った。この対照は API 自体が常に無効という説明を退けるが、クロス PID の所有権と別画面座標のどちらが差を生んだかは分離していない。外部から Chrome B の位置だけを動かす経路は未実証。
- **A の疑似フォーカス復元：** B を移した 160ms 後、B への defocus を送らず A に 0x0d focus record を送った。3/3 で status 0、A のキー状態は戻らず、位置だけは 3/3 復元した。前面の奪い返しを伴う復元と、入力が最初から途切れないことは別。
- **Chrome 固有かを反証：** 同じ仮想画面に同じ AppKit PID の B を AXPosition で動かすと、3/3 で移動と復元を確認でき、A は 28/28 字、A のキー離脱も B のキー化も記録されなかった。したがって同じ PID であることや画面間移動だけで一般にキー離脱が起きるわけではない。Chrome の移動・フォーカス処理とウィンドウサーバーのやり取りのどちらが切り替えを始めたかは、この外部観測では区別できない。
- **make-key を追加：** [cua の key record](https://github.com/trycua/cua/blob/c41cbc0c629bcf7eafea959a6ed4919b9717eecf/libs/cua-driver/rust/crates/platform-macos/src/input/skylight.rs) に従い、0x0d に 0x01/0x02 を追加した（B への defocus なし、前面変更要求なし）。A に送る復元では 3/3 で全 status 0、A は 4 字で停止したまま、B は移動後も AXFocusedWindow だった。
- **状態を維持する介入：** B 移動直後から 450ms の観測で、見失った A へ 10ms 待機を挟んで繰り返し 0x0d を送った。3 試行で 29・28・28 回すべて status 0 でも A は各 4 字で停止、B が AXFocusedWindow のまま。前面 PID とポインタに異常はなく、B の矩形は全て復元した。このレコードを繰り返すだけでは A の入力経路を維持できない。

### 画面間移動と Space の追試

仮想画面を先に作り、同じ表示上で Chrome B の AXPosition を一括変更する試験と 12 段階に分ける試験を行った。段階移動では別画面に矩形がかかってからも A のフォーカスが維持され、3/3 で B の Space が変わった最初の段階観測で B がフォーカスされた。一括移動の 1 回では Space が変わった観測の後に B のフォーカスが現れたため、完全に同時とは言えない。別画面にまたがったことだけでは説明できず、Space の切替に関連するが、その切替自体が原因かは未確定。

`spans-displays=true` を書き込み Dock を再起動しても、生きている GUI は別々の Space のままだった。共有 Space を検証できず、共有条件の入力試験は行っていない。ログアウト直後の自動ログインは確認できないため実行せず、設定を元の未設定に戻した。別 Space のまま `SLSMoveWindowsToManagedSpace` で Chrome B を先に割り当てる試みも、移動前の読み戻しで変更なし。引き続き B をその場に置く AX 操作が第一候補。[試行別結果](RESULTS.md#画面間移動と-space-の追試)

### キーを送らず同じ結果を起こす

- **Enter の代替：** B の送信ボタンへの AXPress は実際にフォームを送信した。入力欄への AXConfirm は status 0 でもフォームになにも起きなかった。どちらの試行も A に合成 HID 48 字が届いた。
- **Tab の代替：** B の次の入力欄への AXFocused=true で、B 内部の `document.activeElement` だけが `controlled` に移った。A は 48 字、外部の A フォーカス離脱と A の DOM blur は観測されなかった。Tab の既定順・キーハンドラを再現したものではない。
- **テキスト設定と入力イベントは別：** B の input は AXFocused で B 内のフォーカスを得ても、AXSelectedText で挿入できなかった（0/3）。B の contenteditable は AXValue で DOM が更新された（3/3）が、対象の `input` イベントも、それを購読する簡易モデルの更新もなかった。両条件で A は全 6 回、合成 HID 48 字を維持。見える文字が変わっても、アプリが入力として受理したとは限らない。[試行別結果](RESULTS.md#ax-でのカーソル挿入と-contenteditable-のイベント)
- **直接キーの対照：** A がキーのまま PID 宛てに Enter、Tab、Command-Enter を送ると B ではなく A に届いた。Tab は A で入力継続を止め、Command-Enter は A の試験用ショートカットを発火させた。B だけに 0x0d を送ってから `7` を投げても A に混入した。一つの状態を設定するだけでハードウェア経路と PID 宛て経路を分けられたわけではない。
- **B への make-key 追加：** B にだけ 0x0d と 0x01/0x02 を送ってから PID 宛てに `7` を送った。3/3 で A はフォーカスと合成入力 48 字を維持したが、3/3 で `7` も A に入り B は空。A を失わずに B をキーにできたのではなく、B へのキー配送が成立しなかった。
- **対照の限界：** B を AXRaise し、B の入力欄に AXFocused を設定した対照では B の AX/DOM フォーカスは確認できたが、PID 宛てと HID 宛てのどちらでも Enter / Tab / Command-Enter の DOM keydown を確認できなかった。真のキー受理を校正できなかったので、B のショートカットが一般に使えないとは言えない。A に誤配送された事実は、別の並行試行の実際の DOM イベントから確認した。
- **日本語と IME：** B への日本語確定文字列の直接設定（3/3）に加え、Kotoeri を一時有効にして、A の未確定「か」と B のパネル経由 AX 操作を同時に試した。中継あり 9/9 で A の変換は継続し、Return で同じ「か」が確定した。中継なしは 6/9。残りは変換の開始または事前のフォーカス照合で失敗しており、中継を開始するまでのセットアップは不安定。物理キーボード・複数文節・候補選択の検証ではない。[試行別結果](RESULTS.md#a-の日本語-ime-と-b-の-ax-中継)

フィクスチャ改修後の通常起動 → 後から AX 有効化 → 位置固定の `takeover` も 3/3 で再現した。B のクリック 1 回、140 字、下端（462pt）が A の合成 HID 48 字と並行。旧フィクスチャとフォームの高さが異なるため下端も異なる。最大サンプル間隔は 15.311ms。

ユーザーにとって重要なのは macOS に対して「行儀がよい」手法かではなく、入力が一度も奪われず、途中で安全に引き取れるか。私的なレコードや短時間のフォーカス介入も実験の候補になるが、どちらの窓に実際に届いたかで採点し、対照で成り立たない経路は日用の `takeover` に入れない。

## 17:00時点の結論

1. **OS 上の自作プログラムで実現できるか：限定的にできる。** 通常起動後の Chrome で AX を有効化し、既存 B をその位置のまま要素単位で操作すると、同じ PID の A に合成 HID 入力が続いた。A/B を切り替えなくてもクリック、テキスト設定、スクロール、フォーム送信ができる。既存ログイン、実データや物理入力まで検証したわけではない。
2. **純正 Skydive でできるか：未判定。** VM では Skydive/Codex を実行しておらず、直接操作も、環境を変えれば同じ指示で AX が選ばれるかも測っていない。第三者の調査結果は実験を設計するための手掛かりであり、純正の同一 PID 入力分離を示すものではない。
3. **実行前に安全と判定できるか：検証済みの操作単位に限る。** 同じ PID・ウィンドウ ID と要素を照合し、対応する AX アクションが確認できるときに限って開始し、A の離脱や対象の入れ替わりを検出したら中止する。AX が使えるというだけでは無干渉の保証にはならない。未対応のキー、座標クリック、IME を勝手に代替送信せず、引き取りを求める。

**最終試験の結果：** AX で実際に B をキーにしてから PID 宛てに送れば、同じ PID でも B に `789` が届いた。ただし強制切替で A の 32 字が完全一致したのは 1/6。残る 5 回で各 1 字欠落し、最大保留は 432ms。意図的に設けた休止中は A/B とも 6/6 一致したが、保留キーはゼロ。いずれも前面 PID とポインタ位置は不変なのにウィンドウ順が変わり、A は約 0.3 秒 blur した。一方、**キーを切り替えず、同一画面で A の背後に B を完全遮蔽、または B の 94% を画面外に寄せる**と、各 3/3 で A の入力、B の AX 操作、ScreenCaptureKit の時計領域更新、B の矩形復元を確認した。この AX 移動では右端 40px 幅が画面内に残った。[試行別結果](RESULTS.md#最終ラウンド同一-pid-の入力保留再送)

| 区分 | 判定 |
|---|---|
| Skydive-only | 実行未検証。ウィンドウ名・配置・AX 露出で操作経路を誘導できるかは仮説 |
| helper / proxy | 非アクティブなパネルから既存 AppKit B と Chrome B への AX 中継を実測。拡張画面の Chrome パネルも名前付き AX で成立。純正がこのパネルを見つけて AX を選ぶことは未検証 |
| own-engine | 位置固定のウィンドウ単位 AX が実測済みの第一候補。未校正の対象へのキー送信や自動移動は採用しない |
| 未解決 | 実機の物理入力・IME・実プロファイル、純正の入出力経路、Canvas・汎用ショートカット、音声での追加指示・引き取りまで含む体験 |

**最有力案：** 再起動・別プロファイル・別画面を必要としない、既存 B 専用の位置固定 AX エンジン。必要なら撮影を独立した閲覧経路にし、対応外操作は人間へ返す。

**反証実験（1 件）：** 物理 Mac の同じログイン・普段の Chrome プロファイルで、同一 PID の A の試験用下書きに既知の文を物理入力し続け、既存 B の無害な試験フォームに対して、位置固定の AX 連続操作を 3 回行う。対照はエンジンなしの同じ入力。A の文字欠落・重複・順序違い、A の blur、ポインタ移動、B の誤操作、もしくは B の期待結果に一度でも失敗すれば、その環境・操作について無干渉の候補を反証する。

### 拡張ディスプレイとして扱わせる場合

**拡張の表示領域と、独立した人間・AI の入力先は別。** 1280×720 の非ミラー仮想画面そのものは作成・撮影・解放できている。B 本体をそこへ移すと、同一 PID の Chrome では 3/3 で B にフォーカスが移り、A は 48 字中 4～5 字で停止した。単なる画面内移動や同一 PID の AppKit ではこの現象はなかった。従って拡張画面を却下する理由は「仮想画面を作れない」ではなく「Chrome 本体を画面間で動かす方式では、測定した条件で入力を守れない」こと。

別案は **拡張画面を AI の閲覧・操作面とし、B 本体を元の画面に残す**こと。非アクティブな補助パネルが ScreenCaptureKit で B の画像を繰り返し取得し、名前付きコントロールの押下・値設定を B の AX 操作へ中継する。座標入力はミラー上の位置を B の座標へ変換し、B の AX ヒットテストが既知のボタンを返す場合にのみ押す。位置移動・ツールバー・Canvas にフォールバックしない。

**拡張画面のパネルを AX クライアントで操作すると 3/3 成功。** 画面を付けて試験窓の配置を整えた後、A の入力 48 字の間に、拡張画面内にあるパネルから主画面の B へクリック・140 字・スクロールが届いた。時計領域は各 12 枚で異なり、操作中の A のキー状態・前面 PID・ポインタに異常観測なし。拡張画面の解放直後には B の矩形が変わり、元に戻すには明示的な復元が必要だった。別画面が入力を分離したのではなく、画面は閲覧先、AX が操作を分離した。入力中の表示接続・切断や純正での挙動は保証しない。

一方で、パネル PID 宛てのクリックは実行した 8 回すべてで B に届かなかった。画像座標からの AX ヒットテストは位置固定で 2/3（1 回は入力前中止）、完全遮蔽では 0/3。遮蔽時は別の AX 要素がヒットし、クリックを拒否した。純正が座標操作を選ぶ場合まで成立したわけではない。[配置・経路別の結果](RESULTS.md#chrome-ミラーパネルと拡張ディスプレイ)。

純正での反証は、実機の同じ Chrome PID で、直接 B、同一画面のパネル、実拡張画面のパネルを同じ操作指示で各 3 回比較すること。拡張画面は入力前に用意し、人間が A に物理入力する間に前面 PID、重なり順、ポインタ、A のフォーカス・入力・クリック、B の DOM 効果を記録する。終了後は試験用の拡張画面を解放し、B の位置を必要に応じて復元して下書きと合わせて照合する。パネルを操作対象として見つけられない、または A の物理入力／フォーカス／ポインタを奪う場合は、その配置での純正併用案は不成立。[実機手順](README.md#chrome-のライブミラーを操作対象にする)。
