# 仮想ウィンドウ：目標仕様と現状

2026-12-15 の目標仕様に照らした判定。別 PID・別プロファイル・別 GUI セッションは手段であり、成功条件ではない。人間側が一瞬でも入力先を失えば失敗。以下の研究測定は隔離 VM の合成データ・自作の操作または計測ツールによる。

[同一 Chrome インスタンスでの入力追試と探索候補](SAME-INSTANCE.md)。純正クライアントの検証はユーザーが実機で行うため、VM では実施しない。

[代理映像・座標中継 Phase 2](../proxy-relay/RESULTS.md)：VM の自作クライアントは、代理の AX ツリーを使わず、更新映像を読み直して Chrome B の移動ボタンを 3 回続けて操作した（タグなし PID 投稿、内部 AX 中継、accessory／regular 各 3/3）。HID／セッション投稿はカーソルを移動させ、所有アプリの明示的なアクティベーションはパネルが非キーでも A を中断した。純正 Skydive／Codex の実機所見とは別判定。[独立ヘルパーの実機検証手順](../proxy-relay/REAL-MAC.md)。

以下は個別 Spaces（標準設定）の判定。共有 Spaces は実験用で、製品の前提にしない。[インストール済みアプリの測定と制約](PRODUCT-VIRTUAL-WINDOWS.md)。

代理ヘルパーの追試では `.regular → .prohibited` 後に Dock／Cmd-Tab から消え（約1秒後の1試行）、PID 座標クリックはアプリ止まり。早期 yield でも A の blur を防げなかった。一方、別条件の `.accessory` では PID 投稿から Chrome B の合成スライダー・スクロール・テキスト値を内部 AX 経由で各 3/3 更新（確定済みの A ドラフト）。純正クライアントとの互換性や任意の操作は未実証。

[固定ベースライン](../proxy-relay/baseline/README.md)では、実機の無改造 Skydive／Codex が仮想画面上の非キーパネルの画像から Chrome の合成ボタンを操作した。新しい[ライブ中継](../proxy-relay/generic/REAL-MAC.md)は VM の自作クライアントで画素→座標→Chrome DOM→更新画素の3ステップを仮想画面各3/3で完走。未確定の「か」を作れた2/2で維持した。ライブ版の純正クライアント互換性は未検証。

| 仕様の場面 | 自作エンジン／Parachute | 無改造 Skydive・Codex Computer Use |
|---|---|---|
| 進捗を覗く | TextEdit の AX 編集と Safari のテストページでプレビューを閉じても画素が更新。Chrome 3 窓の同時更新は、A による遮蔽を使う自作プローブで確認したのみ。最小化では更新停止。 | 窓の発見・継続撮影とも未試験。プレビューが見えるだけでは合格ではない。 |
| 途中から任せる | 窓の移動・復元は一部アプリで成功。同じ窓の未保存作業・スクロール位置を引き継ぐ通し試験は未実施。 | 未試験。 |
| カメラを見る | Mac と iPhone を別仮想画面へ出す現行機能はユーザー確認済み。 | プレビューを閉じたまま両映像を区別して読む試験は未実施。 |
| 同じアプリを使う | 一度もキー外観を要求していない Chrome B では AX クリック・入力・送信・スクロール・同一タブ遷移を確認。キー履歴のある窓のパークと `target=_blank` は A の変換を中断。汎用キー／マウス配送は未実証。 | 未試験。 |
| 独自 UI | Chrome Canvas の画素変化と SCK 撮影を確認。任意 UI のドラッグ・取り消し・結果確認は未実証。 | 未試験。 |
| 別の窓が開く | TextEdit の新規窓は自動パーク・編集・復元できたが、パーク前に物理画面と交差した。Safari もパーク前に交差。Chrome の汎用的な非アクティブ新窓生成と、人間／AI が開いた窓の識別は未実証。 | 未試験。 |
| 対象がなくなる | 閉じた対象へのクリックを拒否し A の入力を保った試行が 1 回。再現性は未確認。 | 未試験。 |
| 普段の環境を使える | 同じ GUI セッションと Chrome PID の合成試験は実施済み。普段のログイン・設定・未保存作業での日常利用は未検証。 | 未試験。 |

### インストール済みの Safari／TextEdit：操作と露出を分けて測定

- **Safari:** AX メニューから新窓を作って自動パーク後、AppleScript でその窓にローカルの合成ページを読み込んだ。AX ボタンでカウンターを更新し、プレビューを閉じたまま 12/12 フレームで異なるハッシュを取得、Space 1 と元の矩形に復元する一連の試行が 2 回成立。いずれも Chrome A の「か」は Return まで未確定だった。別の 1 回では時計は更新したが AX ボタンが見つからなかった。
- **パーク前の物理画面との交差:** `CGWindowListCopyWindowInfo` のオンスクリーン窓 ID と矩形を目標 5 ms 間隔で追跡。通常条件の Safari 2 回は交差区間の推定範囲が **47–71 ms、54–231 ms**、TextEdit 2 回は **0.2–124 ms、23–38 ms**。観測間隔は一定でなく、これはウィンドウ一覧上の交差であり、遮蔽の有無や実際に描画された画素・フレーム数までは測っていない。
- **オーダー対照:** パーク済み窓に AXRaise し、Chrome A に戻してからも対象アプリ内でその窓が CG 窓順の先頭であることを確認。新窓は仮想画面から始まらず、物理画面と交差した（Safari **172–190 ms**、TextEdit **11–27 ms**、有効各 1 回）。Safari の残りは窓順条件、TextEdit の残りは IME 準備を満たさなかった。CG の順序はアプリ内部の main window 状態と同じとは限らない。

生ログ: `~/.devin-files/parachute-virtual-windows/fixture-exposure.log`、`fixture-ordered-final.log`、および各ログにある `exposure-*.log` と `fresh-*.log`。

### Chrome：タブの選択・リンク・親ウィンドウのキー状態

- リンクの `AXURL` は取得できたが、`target=_blank` 要素に `AXOpen` はなく、公開アクションは AXPress／AXShowMenu／AXScrollToVisible のみ（2/2）。同じ URL を持つ **同一タブ用リンク**を AXPress すると B の既存タブが遷移し、A は Return まで変換を維持（2/2）。`_blank` 自体の動作を上書きしたわけではない。
- `AXShowMenu` 後に Chrome の AX フォーカス要素・ウィンドウなども探索すると **Open Link in New Tab** が見つかった（Chrome 所有の layer 101 の窓も観測）。AXPress で B にタブが増えたが、B がキー外観を要求し、A は blur して早期確定（2/2）。フォーカス移動後の AX 窓タイトルは新タブ C ではなく元の B だったため、新タブの選択と親ウィンドウのキー化は同じとは限らない。
- 診断用の CDP ⌘クリックでは、新タブ C が B に作られ、そのタブの `AXValue=0`（未選択）を取得。それでも B のキー外観要求、A の blur と早期確定が起きた（2/2）。前面タブの選択は A の中断に必須ではない。ただし、この操作にはクリック配送も含まれ、生成そのものが原因とは結論できない。AppleScript の新規タブ作成は C を選択して B をキー化し、A の変換を終えた（有効 1 回、残り 1 回は IME 準備失敗）。
- 同じ Chrome PID で B だけを一時 CDP ブラウザーコンテキストに置き、B をキー化せずタブを用意した対照では、**既存の未選択タブの AXPress** で B/C の可視性が切り替わったが、B のキー外観要求はなく A の変換を維持（2/2）。入力配送なしの **CDP バックグラウンド生成**も、C が B に未選択で増え、A の変換を維持（2/2）。いずれも Return で初めて「か」を確定。タブ選択・生成のどちらも単独で必ずキー化するわけではない。同じブラウザーコンテキストではこの対照を成立させられず、CDP は汎用製品経路ではない。

生ログ: `~/.devin-files/parachute-virtual-windows/chrome-tab-{mechanism,modifier,private}.log` と、各ログにある WindowServer トレース。今回のバッチでは 15 秒の画面取得・窓一覧ウォッチドッグは発火しなかった。

### 生成前の配置・Chrome の対照・ウィンドウプール

- **AXMain / AXFocused:** 仮想画面上の起点窓に AXMain=true を設定すると、Safari・TextEdit とも各 2/2 で読み戻しは true（各 1 回は false→true）。AXFocused は両アプリとも書き込み不可、setter が成功を返しても読み戻しは false（各 2/2）。全 8 窓は最初に物理画面と交差し、Chrome A は Return まで変換を維持した。AX の main 状態だけでは今回の生成位置は変わらず、内部の key や最後の操作窓を変えた実験ではない。
- **保存された配置:** TextEdit はパーク中の合成起点窓を閉じて File → New を実行（1 回）。新窓は物理側に出た。TextEdit が閉じた窓の位置を永続化したかは未確認。Safari は quit 後も `NSWindow Frame BrowserWindowFrame` に仮想側の矩形が残ったが、PID が変わるコールド起動で物理側に Start Page が出た（1 回）。元のページを復元するセッションまでは成立していない。どちらも A は Return まで変換を維持。
- **早期通知:** `AXCreated` は観測した同一 ID の `AXWindowCreated` より約 23–229 ms 早かった。両通知から既存の同期移動処理を呼ぶ試験版でも物理側との交差が残った（Safari 1 回 210–238 ms、TextEdit 2 回 141–165 ms と 69–299 ms）。Safari は復元項目の特定にも失敗。通知の先行は安全に移動可能な時点の先行を意味せず、比較条件も完全には揃っていない。短縮を実証できず、試験版は残していない。
- **Chrome 159.0.8154.107:** 同じ CDP バックグラウンド生成・AX 移動・⌘クリックを通常／一時コンテキストで比較。各 2/2 で B に未選択タブが増え、同時に B が active-key appearance を要求し、A が blur して Return 前に確定。今回の操作では一時コンテキストでも防げず、CDP で生成したことだけでも防げない。これまでのクリックなしの成功と区別する。
- **プールの診断:** 同一 PID・通常コンテキストで、同じローカル合成ページを載せた B と予備 B2 を事前にパーク。B2 を割り当て、AXPress で既存タブを遷移させても同一ターゲット ID と窓を保持した。A の変換中に予備 B3 を補充してパークした後も A は Return まで変換を維持（2/2）。この補充の B3 は物理側から始まった。別の対照で、CDP の作成時に仮想側座標を指定すると、B3 は最初に観測した時点から仮想内（58・36 サンプル、物理交差 0）で、A は Return まで変換を維持（2/2）。これは無露出の証明ではない。同バージョンの `TargetHandler::CreateTarget` は `Navigate` が戻った後に `SetBounds` を呼ぶため、ポーリング間に物理画面に出た可能性が残る。通常プロファイルでの補充、任意 URL の AX 遷移、既存の作業内容を持つ窓の貸し出し、無改造クライアントは未検証。

**次に切り分ける対照:** Chromium [159.0.8154.107](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.107/) では、`browser_navigator.cc` が背景タブで `ADD_ACTIVE` を解除し、CDP の直接生成は `kShowWindowInactive` を指定する。一方、`InputHandler::InputInjector::InjectMouseEvent` は転送前に `RenderWidgetHostImpl::Focus()` を呼ぶ。これはページフォーカスであって、macOS のキーウィンドウ切替を直接呼ぶわけではない。同じ場所に CDP で移動だけを送った対照はタブを増やさず A を維持（2/2）。押下だけの対照は未測定で、押下配送・リンク処理のどちらがネイティブのキー要求を誘発するかは未特定。

次は合成プロファイルの拡張で、対象窓を明示したクリックなしの `tabs.create({windowId, active:false})` と `windows.create({focused:false,left,top})` を測る。前者は `OpenTabHelper` で背景タブ指定に入り、後者は `WindowsCreateFunction` で `initial_bounds` を設定してから `ShowInactive` するため、同じ見かけの指定でも CDP の事後配置と順序が異なる。実行時にその矩形が採用されるかはまだ未検証。物理ディスプレイには識別できる合成パターンを使い、SCStream の表示時刻・フレーム状態・間隔を記録して、窓一覧の交差と実画素を同じ試行で比較する。既送フレームだけを分母にせず、欠測区間と静止フレームを区別して報告する。ディスプレイの構造を変える試験は今回は追加していない。

生ログ: `~/.devin-files/parachute-virtual-windows/born-virtual-{ax,native,chrome,pool,positioned}.log` と `ax-created-candidate.log`。座標の交差は画素露出とは別であり、幾何計測で OS の原理的な制約や露出フレーム数までは断定しない。

### メニュー作成と Chrome 拡張による対照

- **メニュー作成の試験版:** インストール済み試験版の最終バッチで Safari と TextEdit は各 2/2 でパークと復元を確認した。Chrome A は前面かつ同じ AX フォーカス窓に戻り、ページの blur は記録されなかった。Chrome の通常の新窓でパーク・復元が成立したのは前のビルドで 1 回のみ。拡張入りの最終バッチは 1 回がタイムアウト、もう 1 回は新窓と同時期に出た「Change back to Google?」を試験ハーネスが選んだため対象窓を確定できなかった。その試行で A は blur と focus を記録した（イベント受信時刻の差は約 573 ms）。変化がメニューの表示中だけだったとは確認できない。作成後の Chrome 窓で変換中の操作を試す段階もセットアップで止まった。製品の自動プールは未実装。
- **`tabs.create({windowId:B, active:false})`:** 合成プロファイルで 2/2、C が同一 PID の仮想側 B に追加されて未選択。B の active-key appearance 要求なし、A はフォーカスを保ち Return で「か」を確定。Chromium 159 の `OpenTabHelper` は背景タブの disposition を選び、`browser_navigator.cc` では `ADD_ACTIVE` が外れる。既報の CDP ⌘クリックは同じく未選択タブを作ったのに A を中断した。新しいタブを選ぶことは中断の必要条件ではなく、クリック経路とこの API 経路は同一ではない。ネイティブキー要求への正確な呼び出し元は未特定。
- **`windows.create({focused:false,left,top})`:** 仮想側の x = −1210 を指定しても 2/2 で返却値・窓一覧とも物理側の (60, 110)。新窓の active-key appearance 要求なし、A は blur せず Return で「か」を確定。`WindowsCreateFunction` は指定位置を検証し `initial_bounds` を設定して `ShowInactive` を使う。一方、CDP は `Navigate` 後に `SetBounds` を呼ぶ。拡張の呼び出しで実際の初期位置が合わなかった下流経路は未特定。仮想側での補充に使える結果ではない。
- **物理画素の計測は未成立:** メニュー作成後の物理画面との矩形交差は Safari の各試行で 8・9 サンプル、TextEdit で 10・20 サンプル。物理 SCStream は最小間隔の指定なしで動作（モードの報告値は 60 Hz）。complete/idle は Chrome 79/508・43/40、Safari 37/43・30/35、TextEdit 26/21・29/87。全試行にコールバック時刻の間隔が開く箇所があり、静止による省略と欠測を区別できていない。Chrome のマゼンタ新規タブ画像はウィンドウ内で描画を確認できず、Safari/TextEdit の作成直後の窓もマーカーで検証できていない。マーカー陽性 0 は露出 0 を意味しない。通常の自動パーク経路の画素計測も未実施。

生ログ: `~/.devin-files/parachute-virtual-windows/new-menu-{extension,smoke-2,smoke-final}.log` と `new-menu-smoke-yrvgxln1/`。

### 拡張なしの Apple Events：タブ選択とキー外観は別

- **Chrome の空タブ:** 同一 PID の仮想側 B に `make new tab at end of tabs` で空タブが増えた（2/2）。B のページは `visibilitychange` を記録したが、B の active-key appearance 要求と A の blur はなく、A は Return で「か」を確定した。Chromium 159 の `WindowAppleScript::insertInTabs:` は `AddSelectedTabWithURL`、添字付きの挿入は `kNewForegroundTab` を使う。拡張の背景タブとは違い、B 内でタブを選択しても A のキーを奪わない例になった。
- **Chrome の URL 付きタブ:** AXURL からの作成は試行 1 で対象窓の検索に失敗し、試行 2 では IME の準備が成立しなかった。窓 ID で検索するよう診断ツールを修正したが、このルートで Apple Event を送った有効試行はない。
- **Chrome のマウス対照:** 今回も同じフィクスチャの ⌘クリックの有効試行で、B の active-key appearance 要求・A の blur・Return 前の「か」の確定を観測。もう 1 回は IME の準備不足でクリックなし。クリックなしの成功はタブの作成・選択だけでは A の中断が必然でないことを示すが、クリック配送のどの段階がキー要求を出すかは未特定。
- **Chrome の新窓:** `make new window with properties {bounds:…}` の有効試行では x = −1210 を読み戻し、窓一覧でも最初から仮想側（物理交差 0/56）。それでも新窓の active-key appearance 要求が出て、A は blur し Return 前に「か」が確定した。Chromium 159 の `WindowAppleScript::initWithProfile:` は作成時に `Show()` を呼ぶ。配置の指定、表示、キー取得は同じ保証ではなく、この観測は無露出の証明でもない。作成直後に bounds を設定する経路は、両試行とも IME の準備が成立せず未評価。
- **Safari:** 有効試行では `make new document` が物理側に新窓を作った（10/10 サンプルが交差）。仮想側の B を指定した `make new tab` は新しいタブを同じ窓に作り、B の物理交差は 0/60 サンプル。両方とも A は blur せず Return まで変換を維持。Safari のタブ作成は新窓の補充経路ではない。
- **TextEdit:** 有効試行では `make new document` が物理側に新窓を作った（12/12 サンプルが交差）。続く `first window whose document is doc` が `-1700` を返したため、bounds の setter は実行されなかった。A は blur せず Return まで変換を維持。
- **物理画素の採点方法:** 物理 SCStream に 1/60 秒を指定し、合成ページのマゼンタ領域の色を CSS で連続変化させた。物理画面上に意図的に表示した正の対照では検出できた。指定は最短フレーム間隔であり、静止時に complete を出す指定ではない。complete／idle と PTS 上の 60 Hz スロット欠落推定を分ける。欠落は変更のないフレームの省略を含み得るため、ドロップの確定数ではない。
- **物理画素の結果:** Chrome の bounds 付き作成では正の対照が 10 フレームで陽性、本試行は complete 9／idle 13、閾値を超えたフレーム 0、欠測候補 8。Safari の新窓では正の対照が 11 フレームで陽性、本試行は complete 21／idle 44、閾値を超えたフレーム 0、欠測候補 155 だった。ただし Safari 本試行では 5 フレームに閾値以下のマゼンタ画素があった。正の対照だけでは実際の窓サイズや表示状態での検出感度を保証できず、いずれも無露出とは判定しない。TextEdit の文書にはこのマーカーを描画しておらず、実画素は未測定。

Chrome の空タブ作成は有望な補助手段だが、URL を開く経路や予備窓の補充は検証できていない。今回は製品の作成・プール経路に組み込まない。

生ログ: `~/.devin-files/parachute-virtual-windows/apple-events-loop.log`（試行ごとのログと WindowServer トレースへのパスを含む）。

### Apple Events で URL を開く：Chrome と Safari の差

対象はタイトルではなくブラウザーの window ID で指定した。Safari では AX/WindowServer の ID と Apple Events の ID が一致した。Chrome の Apple Events ID は別なので、診断では同じフィクスチャの CDP window ID を使った。

| 操作 | Chrome A の変換 | B のタブ選択 |
|---|---|---|
| Chrome：URL 付きで新規タブ | 有効試行 1/1 で B が active-key appearance を要求し、A が blur して Return 前に確定 | 新しいタブを選択 |
| Chrome：未選択の空タブの URL を設定 | 有効試行 2/2 で B が active-key appearance を要求し、A が blur して Return 前に確定 | 元のタブを維持 |
| Safari：URL 付きで新規タブ | 有効試行 2/2 で B の active-key appearance 要求・A の blur ともになく、A は Return で「か」を確定 | 元のタブを維持 |
| Safari：未選択の空タブの URL を設定 | 有効試行 1/1 で B の active-key appearance 要求・A の blur ともになく、A は Return で「か」を確定 | 元のタブを維持 |

Chrome のケースではクリックを送らず、未選択の空タブを遷移させるだけでも A が中断した。Chromium 159 の [`TabAppleScript::setURL:`](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.107/chrome/browser/ui/cocoa/applescript/tab_applescript.mm) は、作成時の URL を保持して WebContents ができた後に設定し、既存タブと同じブラウザー起点の `WebContents::OpenURL` を使う。ネイティブのキー要求を出す箇所までは特定していない。Chrome のタブ URL 経路は製品機能に組み込まない。

Chrome の新窓は、前回の有効試行で仮想座標に出ても生成時点で A の変換を中断した。今回の生成後の AX 操作との比較では開始前に未確定入力を確認できず、生成時以外は安全だとは確認できなかった。新窓は AI が随時作る経路にせず、試験版メニューのようなユーザーが開始する操作に限る。

Safari の新規 URL タブは診断で A の変換を維持したが、パーク済みウィンドウを指定する試験実装では、インストール後の試行がパーク段階で止まり、タブを開くイベントを送れなかった。Automation の許可、予備タブ補充、開いたタブの AX クリック・入力・スクロール、プレビューを閉じたままの復元は未確認。Chrome と Safari のタブ操作は既存の試験版 ZIP に組み込まない。

生ログ: `~/.devin-files/parachute-virtual-windows/apple-events-url-{loop,followup}.log`、`apple-events-safari-product{,-2,-3}.log`。

### Chromium 159：URL 設定はコミットを待たずに窓のアクティベーションを要求する

`TabAppleScript::setURL:` は `OpenURLParams::CreateBrowserInitiated(kCurrentTab, PAGE_TRANSITION_TYPED)` を使う。[そのコンストラクタ](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.107/content/public/browser/page_navigator.cc) はブラウザー起点を `user_gesture=true` にする。クリック配送は不要。[Chrome の WebContents delegate](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.107/chrome/browser/ui/browser_web_contents_delegate/browser_web_contents_delegate.cc) はこのフラグで `kShowWindow` を選び、[`Navigate` の `ScopedBrowserShower`](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.107/chrome/browser/ui/navigator/browser_navigator.cc) がナビゲーション開始処理を抜ける際に `Show()` を呼ぶ。[`BrowserView::Show`](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.107/chrome/browser/ui/views/frame/browser_view.cc) はすでに表示されている窓で `Widget::Activate` を選び、macOS の [`NativeWidgetMac::Activate`](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.107/ui/views/widget/native_widget_mac.mm) はネイティブ窓に [`makeKeyAndOrderFront:`](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.107/components/remote_cocoa/app_shim/native_widget_ns_window_bridge.mm) を要求する。この経路にはサイト変更、コミット、選択中のタブという前提がない。既存の未選択タブでも実測 2/2 で中断したため、タブの非選択化は回避策にならない。

別経路では [`CommitPending`](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.107/content/browser/renderer_host/render_frame_host_manager.cc) が旧ビューの `HasFocus()` とレンダーウィジェットの `is_focused()` を両方確認して新ビューをフォーカスする。[macOS で既定有効のフラグ](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.107/content/browser/renderer_host/render_widget_host_view_mac.mm) の下では、旧ビューの `HasFocus()` は非キー窓で偽。新ビューの `Focus()` は `makeFirstResponder:` で、単独では `makeKeyAndOrderFront:` を呼ばない。タブ切り替え時の `BrowserView` の `RestoreFocus` には可視性と既定有効時の `IsActive()` のゲートがある。Chrome の delegate は選択中のタブの NTP に既定の Omnibox フォーカスを返す。別途 WebContents は初回のブラウザー起点 `about:blank` にも同じ既定値を持つ。実際に Views にフォーカスを要求すると、同一アプリがアクティブかつ対象窓が可視でキーになれる場合に限り `FocusManager` から `Activate` に進み得る。これらのフォーカス経路は、Apple Events が直接要求する `Show` とは別であり、実測でどのスタックがキー要求を出したかはトレースしていない。

前回のログでは B のキー外観要求は URL 付き新規タブで操作の 561 ms 後、未選択の空タブの URL 設定で 101–111 ms 後。どれも新ページの fixture `ready` より先だった。ただし `ready` はコミットの時刻ではない。

[`WebContentsViewMac`](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.107/content/browser/web_contents/web_contents_view_mac.mm) は保存済みフォーカスを復元できなければ `SetInitialFocus()` に進み、既定値に従ってロケーションバーかレンダラービューを選ぶ。Cocoa 側の `SynchronizeFirstResponderWithKeyTrackingWindow:` も `makeFirstResponder:` を使う。レンダラーへのフォーカス伝播は、ヘッドレス、明示的なフォーカス要求、またはキー窓に限られる。ネイティブ窓のキー化とは区別する必要がある。

同一 Chrome PID、事前にキー要求を出さずに作ったパーク済み B での追試。クロスサイトは `127.0.0.1` から `localhost` へ遷移させた。同一 URL 末尾へのハッシュ追加は同一文書の対照。各条件で試行を 2 回開始し、A の未確定文字を確認できなかった場合は操作を送らなかった。

| B の遷移 | AX リンク押下 | Apple Events URL 設定 |
|---|---|---|
| 同一サイト | 有効 0/2 | 有効 1/2。URL 変化、B のキー外観要求 1 件、A blur・早期確定 |
| クロスサイト | 有効 1/2。URL 変化、B のキー外観要求・A blur なし、Return で「か」を確定 | 有効 0/2 |
| 同一文書（ハッシュ） | 有効 0/2 | 有効 0/2 |
| `about:blank` → URL | 対象外（空ページにはリンクなし） | 有効 0/2。CDP で空ページを準備したが、未確定入力の条件を満たさなかった |

操作前の AX では B の子要素にフォーカスと報告された入力欄があっても、アプリの focused element は A の入力欄だった。クロスサイト AX 後は B の子要素が WebArea に変わってもアプリの focused element は A のまま。同一サイト Apple Events 後はアプリの focused element が B の WebArea に移った。サイトを変えること自体では中断を説明できないが、この試行では SiteInstance や RenderWidgetHost の交代を直接記録していない。最小化は未試験であり、`Show()` を回避できるとは見なさない。

Safari のインストール済み再試験ではパーク前にメニューを開けず、続いて `screencapture` が 15 秒を超えて停止したため、GUI 試験を中止した。Safari の Apple Events タブ経路は製品に含めていない。

生ログ: `~/.devin-files/parachute-virtual-windows/chrome-navigation-matrix-2.log`、同ディレクトリの `safari-tab-navigation-installed-1.log`。

### Chromium 159：`set URL` 以外の遷移経路

| 経路 | `Show()` / `Activate()` との関係（ソース） |
|---|---|
| Apple Events で空タブ → Omnibox の `AXValue` と `AXConfirm` | [`OmniboxViewViews::HandleAccessibleAction`](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.107/chrome/browser/ui/omnibox/omnibox_view_views.cc) の値設定は `SetUserText` で止まる。[Cocoa の `accessibilityPerformConfirm`](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.107/ui/accessibility/platform/ax_platform_node_cocoa.mm) は Return を実装していない。実際の Return で候補を確定できれば [`OpenCurrentURL`](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.107/chrome/browser/ui/browser_commands.cc) から `Navigate` に入り、既存窓・同一タブでは `kShowWindow` を指定しない。ただし Return を B の Omnibox に届けるためにフォーカスを要求する別経路は安全と見なさない。 |
| Apple Events で空タブ → `execute javascript "location.href=…"` | [AppleScript ハンドラー](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.107/chrome/browser/ui/cocoa/applescript/tab_applescript.mm) は DevTools の許可条件も確認し、メインフレームの分離ワールドで実行する。[`Location::SetLocation`](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.107/third_party/blink/renderer/core/frame/location.cc) はフレームを遷移させ、通常の同一フレームの HTTP(S) 遷移は [`Navigator::OnBeginNavigation`](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.107/content/browser/renderer_host/navigator.cc) のレンダラー起点経路に入る。前節の `set URL` → delegate → `Show()` は通らない。**Allow JavaScript from Apple Events** は Chrome のプロファイル設定であり、OS グローバル設定ではない。通常の Automation TCC とは別。 |
| 同じ `_blank` リンクを `_self` に書き換えて AXPress | Blink の [`AXObject::OnNativeClickAction`](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.107/third_party/blink/renderer/modules/accessibility/ax_object.cc) は文書内でユーザー操作として扱い、クリックを配送する。[`HTMLAnchorElement`](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.107/third_party/blink/renderer/core/html/html_anchor_element.cc) は `_self` なら同じフレームに遷移し、ここでも通常の HTTP(S) 遷移は renderer の `BeginNavigation` を使う。ページ内のフォーカス処理は残るが、前節の `Show()` 経路には入らない。同一タブの診断であり、新規バックグラウンドタブの実装にはならない。 |

再起動後に `screencapture` と ABC を確認し、各バッチで仮想ディスプレイを 1 台だけ再利用した。未確定文字を作れなかった JS の 1 回だけやり直した。

| 経路 | 有効試行 | 遷移結果 |
|---|---:|---|
| 空タブ → Omnibox `AXValue` + `AXConfirm` | 2/2 | 値の読み戻しと両 AX 呼び出しは成功。タブの URL は `chrome://newtab/` のまま。 |
| 空タブ → Apple Events の `location.href` | 2/2 | B の新規タブが URL を読み込み、ナビゲーション前後で B の元タブが選択された。空タブ作成直後の一時選択は別工程。 |
| `_blank` → `_self` に変更したリンクの AXPress | 2/2 | 元のタブが URL を読み込み、新規タブは増えなかった。 |

上記 6 試行で B のキー外観要求と A の blur は記録されず、A は Return で「か」を確定した。アプリの AX focused element も A の入力欄のまま。これはウィンドウの内部キー状態を直接示すものではない。生ログ: `chrome-avoid-show.log`、`chrome-avoid-show-js-followup.log`（`~/.devin-files/parachute-virtual-windows/`）。

試験版は Chrome 向けに、パーク済み窓のメニューから予備タブを用意し、`Prch/OTab` で HTTP(S) URL を受け取る操作を追加した。B の元タブを再選択してから、新規タブの分離ワールドで URL 遷移だけを実行する。B のタブ選択はタブ作成中に一時的に変わる。Chrome の設定は製品側で変更しない。

インストール済み Chrome では、Chrome・Safari 併載候補と最終の Chrome 専用ビルドで各 1 回、同一 PID の A が変換中に製品イベントで B のバックグラウンドタブを開いた。プレビューを閉じたまま AX クリック・入力・スクロールがページに反映され、各 12/12 フレームでハッシュが異なり、物理画面との矩形交差は 0/12。B のキー外観要求と A の blur はなく、A は Return で「か」を確定した。B は元の矩形と Space 1 に戻った。別の Chrome 試行は AX 操作まで同結果だったが、ハーネスが復元メニュー名を見つけられなかった。最終ビルドのみの完全試行は 1 回。生ログ: `chrome-route-installed-{2,3,final-ime}.log`。

Safari の併載候補は、インストール後の試験で窓を選択できず 2 回の E2E 条件を満たさなかったため、同梱していない。生ログ: `safari-route-installed-{1,2,3}.log`。

### Chrome 159：JavaScript Apple Events なしの対照

- **空タブ → NTP ショートカットを AXPress:** 合成プロファイルに登録した URL が新タブで開いたが、B がキー外観を要求し、A は Return 前に blur・確定（1 回）。[NTP のタイル](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.107/ui/webui/resources/cr_components/most_visited/most_visited.ts) はアンカーの既定遷移を止め、[MostVisitedHandler](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.107/chrome/browser/ui/webui/cr_components/most_visited/most_visited_handler.cc) に渡す。そこから `CreateBrowserInitiated` → `WebContents::OpenURL` → 前節の delegate の `kShowWindow` に至る。見た目がページ内のリンクでも、通常の `_self` アンカーとは異なる。
- **未選択の B タブにある `_blank` リンク:** 選択中の NTP は取得できたが、未選択ページのリンクは窓の AX ツリーに現れず、押下できなかった（1 回、A は Return で確定）。押下できたという仮定でも、[Blink の新規フレーム分岐](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.107/third_party/blink/renderer/core/page/frame_tree.cc) から新規タブ用の [`AddNewContents`](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.107/chrome/browser/ui/browser_web_contents_delegate/browser_web_contents_delegate.cc) に入る通常経路は `kShowWindow` を渡す。非選択だけでこの指定が消える根拠は見つからなかった。この試行では新規タブ分岐自体は実行されていない。
- **拡張なしの `_self` ブリッジ:** 既にブリッジページを読み込んだ予備窓／タブなら、協調ページのリンクから任意の HTTP(S) 候補に同一フレームで遷移する設計は可能。前節は既存ページのリンクでのみ動作確認した。新規の空タブにブリッジをロードする問題、ページを変更できない場合、純正クライアントの操作の自動置換は別であり、一般的なバックグラウンド開放経路としては未成立。
- **拡張の対照:** [`tabs.create`](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.107/chrome/browser/extensions/api/tabs/tabs_api.cc) は対象の既存窓を選び、[`OpenTabHelper`](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.107/chrome/browser/extensions/open_tab_helper.cc) が `kNewBackgroundTab`、`user_gesture=false`、`ADD_ACTIVE` なしで `Navigate` を直接呼ぶ。既存窓を対象にするため `kShowWindow` に切り替わる新規窓条件には入らない。対して `tabs.update({url})` は対象タブの `NavigationController::LoadURLWithParams` を直接呼び、拡張 origin で `is_renderer_initiated=true` を設定する。Apple Events `set URL` が呼ぶ WebContents delegate を通らない。どちらも今回の never-key B で成功（各 1 回）：対象は非選択のまま URL を読み込み、B のキー外観要求と A の blur はなく、A は Return で確定した。別の `tabs.update` は準備の Apple Events が B をキー化したため、操作自体は成功したが never-key の有効試行から除外した。CDP と拡張は対照に限り、同じ経路に入る設定不要の外部トリガーは見つかっていない。生ログ: `extension-update-clean.log`。
- **新規ウィンドウ:** [`windows.create({focused:false})`](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.107/chrome/browser/extensions/api/tabs/windows_api.cc) は作成前に `initial_bounds` を渡し、作成後は `ShowInactive()`。以前の試行では非アクティブ化に成功したが、仮想座標が指定どおりにならなかった。Chrome の [Apple Events `make new window`](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.107/chrome/browser/ui/cocoa/applescript/window_applescript.mm) はラッパー初期化中にタブを作り `Show()` を呼ぶ。CDP の配置指定も `Navigate` 後の `SetBounds`。仮想座標への初期配置と非アクティブ表示の両方を満たす標準の外部トリガーは見つかっていない。

JavaScript Apple Events を使う試験経路は上級者向けの明示的な選択に留める。通常のパーク・復元にこの設定は要らない。生ログ: `chrome-no-js.log`、`no-js-and-native-controls.log`。

### Safari／TextEdit：書類作成時の位置と画素を別に測る

どちらもインストール済みアプリの `sdef`（TextEdit は既存の script suite から生成）で `bounds` は `window` の属性であり、`document` の属性ではない。Safari は `make new document with properties {URL:…, bounds:…}` を `-1700` で拒否し、新規窓なし。TextEdit は `{bounds:…}` を含む作成要求を受理したが、最初の onscreen サンプルから 64/64 で物理画面と交差。各 1 回とも A は Return まで変換を維持。閉じた実装であり、これらの結果から別の作成フックが原理的に不可能とは言えない。

Safari の製品候補は再インストールしてから 3 回試行した。1 回はパークできたが操作メニューを開けず、残りはパークのメニュー操作で止まった。タブ開放を送れた試行は 0。Safari は引き続き同梱せず、Chrome 専用の試験版に戻した。生ログ: `safari-retry-installed-{1,2,3}.log`。

物理 1600 px 画面に、幅 622 px の Safari の点滅窓を左端 x=1492 で意図的に出すと、見えている幅は 108 px で、SCStream の complete フレーム 32 枚に各 777 個のマーカーサンプルを検出した。パーク済みの同アプリ起点窓を残して新規作成した観測は次のとおり（各 1 回）。

| 対象 | 最初のサンプルからの物理矩形交差 | SCStream complete / idle | 閾値を超えた画素フレーム |
|---|---:|---:|---:|
| Safari：点滅する fixture 文書 | 0/76 | 34 / 8 | 0 |
| TextEdit：着色済み RTF を開く | 0/92 | 28 / 14 | 計測不能。物理側に表示した同じ RTF も旧閾値では検出できなかった。 |

両方とも最初の窓リスト観測ですでに仮想側で、生成直後の移動の有無は分からない。Safari も 60 Hz 換算の提示時刻に約 7 フレーム間隔の空きがあり、ページの描画開始も窓生成と同時ではないため、検出 0 を露出ゼロとは判定しない。TextEdit の閾値を変えた再試行は、起点窓をパークするメニューで止まった。新規空書類ではなくマーカー入り RTF のオープンを使った。生ログと画像: `partial-marker-autopark-2.log`、`partial-marker-textedit*.log` が示す試行ディレクトリ。

## 純正クライアントの利用可否

[Chrome 159 の Show／Activate ゲートと最小化対照](CHROME-159-WINDOW-STATES.md)。ここでの透過性は、クライアントが通常の観測・入力経路を使い、Parachute 側の操作代行なしに B が A を乱さないことを指す。

VM は arm64、macOS 26.6.2。アプリ一覧・Spotlight に ChatGPT.app / Codex.app なし、PATH とグローバル npm に Codex CLI なし。公式デスクトップの DMG URL は HTTP 200（ダウンロード応答まで確認。未インストール）。[Skydive の提供条件](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac)は、Mac 版 ChatGPT に対象の Pro プランまたは Business Premium でサインインすること（地域条件あり）。[Codex のネイティブ Computer Use](https://openai.com/index/codex-for-almost-everything/) も ChatGPT ログインを案内しており、対象機能が有効なアカウント／ワークスペースと macOS の通常権限が必要。**Skydive、Codex Computer Use はどちらも操作試験未実施**。CLI で API キー認証が使えても、純正デスクトップのネイティブ配送経路を使える証拠はない。

[Responses API の computer tool](https://developers.openai.com/api/docs/guides/tools-computer-use) は、対応モデルへのアクセスがある API プロジェクト鍵で画像を返し、モデルが返す構造化アクションを PoC ソケットへ変換する代替実験に使える。入力を送るのは依然 Parachute 側なので純正クライアントの互換性試験にはならない。ログイン、API 呼び出し、権限変更は行っていない。

| 純正クライアント | 観測・入力についての資料 | Parachute から差し替えられるか |
|---|---|---|
| Skydive | [公式発表](https://openai.com/index/meet-skydive/) はデスクトップ全体のライブ映像を明記。[ヘルプ](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac) は Screen Recording、別の操作権限と独自カーソルを案内するが、CGEvent／AX の選択、送信先 PID、仮想ディスプレイ限定の設定は説明していない。 | 仮想ディスプレイが映像に含まれることと、人間の画面が含まれないことは別。Parachute の個別窓キャプチャへ切り替える公開の接続点は確認できなかった。 |
| Codex Computer Use | [公式案内](https://developers.openai.com/codex/app/computer-use) は macOS の対象アプリ操作と Screen Recording／Accessibility を記載。[外部解析](https://github.com/hqhq1025/codex-computer-use-lab/tree/15effbd) はアプリ対象の取得、AX ツリー・窓画像、要素と座標入力を区別し、PID 宛て配送を報告する。由来・対象バージョンの限界があり、Skydive の証拠ではない。[公開 Codex リポジトリ上の報告](https://github.com/openai/codex/issues/20851) は署名済みの別ヘルパーを記載しており、CLI の公開ソースでネイティブ配送経路を確認したわけではない。 | 対象アプリの窓としてパーク済み B を発見できれば、既存の背景 AX が働く可能性はある。同一 PID の A/B で窓・Space を正しく限定できるか、座標フォールバックが前面化しないかは未検証。 |

OS の公開イベントタップで観測できるのはそのタップを通るイベントであり、任意のプロセス間 AX `AXPress` やアプリ内部の `Show()` を置換する API ではない。座標の再配送だけではリンクの意味や新規タブの意図も分からない。Parachute の `Prch/OTab` や AX 代理パネルは明示的に呼ぶ場合の選択肢で、純正クライアントが元のタブやリンクを操作したときの透過的な置換ではない。次の実機対照は両クライアント別々に、B の発見、A の映像の除外、AX／座標時の focus と IME を独立に採点する。

Codex の [外部バイナリ解析の呼出経路](https://github.com/hqhq1025/codex-computer-use-lab/blob/15effbd/docs/20-last-window-input-dispatch-and-event-backend.md) では、要素の単クリックは AX アクション対応・点の hit test 等を満たす場合に `AXPick` / `AXPress` → `AXUIElementPerformAction`、それ以外の一部の要素操作と座標クリック／ドラッグは合成イベントを対象 PID へ送る。解析は論理的な `postToPid` までで、実行 OS が `CGEventPostToPid` と互換バックエンドのどちらを解決するかは未確認。 [観測側の解析](https://github.com/hqhq1025/codex-computer-use-lab/blob/15effbd/docs/04-native-service-internals.md) は ScreenCaptureKit の画像と AX ツリーを別経路として記載する。いずれも特定ビルドの外部資料で、今回の VM でバイナリを実行・計測した結果ではない。同じ PID の A / B では PID 宛て配送だけで宛先窓は決まらない。

Skydive では公式情報から映像・独自カーソルは分かるが、同じヘルパーや AX／PID 配送を使う根拠はない。実機では、クライアントの表示に A が含まれないことと B の表示が更新されることを先に確認し、次に要素指定と座標指定（選べるクライアントのみ）を別に試す。要素の指定方法を変えただけでは AX 経路が実行された証拠にはならない。

## 別 PID と日常の環境

同じユーザー・GUI セッション内で、終了した合成 Chrome プロファイルを同一 APFS ボリューム上で `cp -cR` し、ループバックの同じオリジンに A と B を接続。コピー元に暗号化 Cookie 行があり、その Cookie で B がサーバー文書を変更でき、A が変更を読めたのは最終系列 **2/3**。残り 1 回は seed 時点で Chrome の Keychain 参照が `-25293`（`errSecAuthFailed`）で失敗しており、B の復号だけが不安定という結論ではない。Cookie の平文や暗号文は抽出せず、暗号化行の有無とサーバー側で合成 Cookie が届いたかだけで採点した。

成功した 2 回では B が同じ初期 localStorage と IndexedDB を読めたが、B の更新は A に反映されず、B だけの URL 訪問履歴も A に現れなかった。サーバー上の変更とブラウザ内の変更は別。起動中のプロファイルのコピー、並行する DB を安全にマージする方式、実サービスの認証は未検証。プロファイル全体を上書きして戻すことは、A の並行変更を失うためマージではない。

TextEdit の `open -n` で同じファイルを 2 PID から開き、B で保存した文字列をディスクと両ウィンドウの文字数で確認できたのは最終系列 **1/3**。残り 2 回は B を前面にする試験準備に失敗。前面へ切り替えて採点したファイル共有の実験であり、無干渉な同時編集や競合解決の証明ではない。

## 現在の GUI での入力追試

- **同一 PID の AppKit フィクスチャ**：A が key の状態で B の窓番号を付けたアプリ内 `NSEvent` と raw fields 付き `SLEventPostToPid` は、全 3 回で `NSApplication.sendEvent:` に B の番号が届いたが、`keyDown:` は A のテキストビューに届いた。HID 対照、`CGEventPostToPid`、raw fields なしの `SLEventPostToPid` もすべて A に届いた。PID 宛ての試験キーは keyboard type 40 を指定したが、そのフィールドだけを変える比較や、`SLPSPostEventRecordTo` によるキー記録は未実施。AppKit でこの配送経路が不合格という結果であり、すべての同一 PID アプローチが不可能とは言えない。
- **Chrome の AX**：`AXManualAccessibility` を要求した背景試験では、3 回ともブラウザ側の AX ノードの一部は見えたが、ページの `AXWebArea` とテスト用検索ボタンを取得できなかった。外側のノードで `AXReplaceRangeWithText` が列挙されても、レンダラーから入力できる証拠にはならない。`AXInsertText`・ページ側の置換／`AXPress` は未判定。
- **A の日本語変換中に B に Return**：別 PID の Chrome A/B では **3/3**、B の合成フォームが送信され、A は自分に Return を送るまで未確定文字を保持した。比較時点で A の前面 PID・AX フォーカス・ポインタ・窓情報に変化はなく、A の DOM blur／compositionend もなかった。計測範囲で never-steal。物理入力・瞬間的な変化・同一 PID・B の独立 IME は未検証。

## 最終順位：同じインスタンスと別 PID

1. **同じ PID・プロファイルで B を仮想画面に事前配置し、AX で操作**：最も要求に近い。同じ Chrome のまま、A の「か」を未確定で維持し、B のクリック・編集・送信が各 3/3。仮想画面に置いた B は SCWindow／SCDisplay の両方で持続的なマーカー変化と時計の更新を 3/3 取得。配置後の計測範囲では **never-steal**。A を戻してから変換を始めたので、配置自体の成功ではない。主画面の完全遮蔽では B の DOM だけ変わり、IME 中の画素は 0/2（別に準備失敗 1 回）。[キャプチャ比較](CAPTURE-SWEEP.md)。
2. **同じ GUI 内の別 PID**：汎用入力ではこの経路が最も強く、合成 Chrome の Canvas ドラッグ・テキスト・スクロールと保存パネルで成功。別 PID への Return と A の変換維持は 3/3（計測範囲で **never-steal**）。ただし普段のプロファイルをそのまま使えない。`--profile-directory` では PID は分かれず、別 `user-data-dir` の APFS 複製もローカル作業を書き戻せないため製品仕様には不合格。
3. **同じ PID の窓生成・リンク、一般入力**：新規タブを開く AX リンクは B を前面化。前面化しない同一タブ遷移でも A の変換が終わる。復元後だけ正常な **brief-steal** も不合格。AX で変更できる UI と、Canvas のように一般入力配送を要する UI は別で、後者は未実証。

いずれも手製のハーネスと合成ページによる結果。実際のアプリ状態、物理入力、純正 Skydive／Codex Computer Use との互換性は未検証。指定どおり純正クライアントは VM では試さない。

### 最終追試：A が「か」を変換中に B を操作

| 順位 | 同一 PID の操作 | 判定 |
|---|---|---|
| 1 | B を約 25% だけ仮想画面にはみ出させる | **配置は never-steal 3/3**。B の Space はそのままで、A の変換・フォーカス・窓枠・窓順・前面 PID・ポインタを維持。SCWindow は 3/3 で画像取得、仮想 SCDisplay は 0/3（`-3811`）。ライブ更新も未検証のため仮想画面経路としては不完全。 |
| 2 | 遮蔽した B を `SLSMoveWindow` で移す | 成功値でも仮想画面との重なりは 0、Space 不変。A は変換・フォーカス・配置を維持したが目的未達。 |
| 3 | B のアドレス欄に AXValue を書く | 読み戻しは一致し A は維持。公開アクションは `AXPress`／`AXShowMenu`、Go／Confirm は見つからず、遷移なし。 |
| 4 | B の履歴 Back ボタンを AXPress | 有効・成功値、A は維持。合成した同一ページ履歴の `popstate` は観測できず、遷移は未確認。 |
| 5 | B のリンクに AX フォーカス→WebArea の既定アクション | リンクのフォーカス属性は設定可能だが、WebArea は `AXShowMenu`／`AXScrollToVisible` のみ。フォーカス変更自体は行わず、未成立。 |
| 6 | 遮蔽した B を AXPosition で仮想画面へ | B は全体が移り Space も切替。A の前面 PID・枠・ポインタは同じでも B がキーになり、A の変換が終了。打ち切り。 |
| 7 | File → New Window | 同じ PID で主画面に新規窓（`[62,122,800,730]`）。A は blur・変換終了。失敗確定のため新規窓は移動せず。 |
| 8 | B の同一タブリンクを AXPress | 遷移先を確認。A の前面 PID・枠・窓順・ポインタ・DOM フォーカスが維持されたまま変換が終了。AX 監視は準備時の通知を受信したが、操作中に焦点変化通知・観測対象の分散通知なし。アプリ内の NSTextInputContext／TSM 文書切替は外から観測できず、原因未確定。 |
| 9 | 仮想画面の B を閉じてメニューから復元 | History → Restore Window は B を元の仮想画面の枠（`[-1270,35,630,535]`）に戻したが、新しい B がキーになり A の変換終了。 |
| 10 | Canvas に連続ホイールジェスチャー | SkyLight で begin/change/end を送信。A は 2/2 で変換・フォーカス・窓・ポインタを維持したが B の wheel イベント 0/2。打ち切り。 |

[最終追試の生ログ](evidence/final-same-instance.tar.gz)。配置だけの成功を仮想画面全体の成功とは数えない。単発の失敗・未成立条件はそこで打ち切り、残した配置・キャプチャ対照は 3 回、Canvas は 2 回で判定した。

## 表示と IME を分けた追加検証

残る壁が「Chrome 内部にある」とは結論できない。Chrome の同一タブ遷移は、計測した OS フォーカスを変えずに変換を終了させたが、その原因が配送・アプリ・テキスト入力サービスのどこにあるかは未特定。

| アプリ | 同じ PID | 別 PID |
|---|---|---|
| Chrome（既報） | AX 編集・送信は変換を維持。AX リンク遷移はフォーカスを保つ場合も変換終了。 | 合成フォームへの Return と A の変換維持は 3/3。 |
| Electron fixture | 同一タブへの AX リンク遷移を 1 回確認。A の「か」は自身への Return まで未確定で、操作前後の AX フォーカス・前面 PID・ポインタも維持。窓順や瞬間的な OS キー変化は未計測。 | 未実施。 |
| Safari | A の変換は自身への Return まで維持したが、B のリンク操作を開始できず、遷移なし。 | 未実施。 |
| SwiftUI fixture | B の AX ボタン起動を 1 回確認。A の `NSTextView.hasMarkedText()`・キー窓を保ち、自身への Return で「か」を確定。B 指定の raw キーは B の反応なし・A の変換が「かq」に変化し不合格。 | 同一 fixture の別プロセスで B の AX ボタン起動、A の変換維持を 1 回確認。AXValue は B の値の読み戻しのみ一致（SwiftUI モデルの変更なし）。raw マウス・キーは B 反応なし。異種アプリは未検証。 |
| Finder / TextEdit | この試験では未実施。 | 既報の TextEdit 保存はこの IME 試験の対照ではない。 |

SwiftUI の `AXSelectedTextRange` は取得可能、`AXMarkedRange` は取れなかったため、fixture 内のフィールドエディタで marked state を計測。Electron の結果は「同一 PID の AX 遷移は常に A の変換を終わらせる」仮説への反例だが、Chrome 側の失敗原因や TSM の関与までは切り分けていない。

| 仮想画面との重なり | 測定結果（表示単独、IME なし） |
|---|---|
| 25.08% / 6.19% / 0.159%（1 px） / 0% | すべて Space 不変・A にフォーカスを維持した配置で SCWindow の画像を取得。**SCWindow の単発画像に正の重なりは不要**。 |
| 1 px、主画面側が露出 | 11.11 秒で 22 枚、時計 22 種類、途中の AX 押下によるマーカー変化が維持。 |
| 1 px、主画面側を A が覆う | 11.37 秒で 23 枚、時計 23 種類、途中のマーカー変化が維持。CG 矩形・窓順で遮蔽を判定、物理画面の目視は未実施。 |
| 0 px、主画面側を A が覆う | 10.91 秒で 22 枚を取得したが、時計は 3 種類のみ。B の DOM でクリックを確認したが、画素のマーカー変化なし。**連続更新が成立した最小値は今回の試験では 1 px**。 |
| 約 25%、主画面側を A が覆う | 10.95 秒、22 枚すべてで時計が更新し、持続的マーカー変化を取得。 |
| 3 窓を仮想画面の境界に配置 | 3 回試みたが、多窓配置の前提チェックで停止。最初の B の遮蔽は確認したが、多窓同時キャプチャは未成立。 |

[表示・IME 比較の試行ログ](evidence/display-ime-matrix.tar.gz)。別の常時最前面窓で覆う条件、人間の画面から約 40 px だけ残す条件、変換中の最小重なりは未検証。

純正 Skydive/Codex は今回も VM で試さない。実機では同一 Chrome PID の A で「か」を未確定にし、B の同一タブリンク操作中の A の変換と B の遷移を別々に確認すると、今回の分岐を直接比較できる。

## Chrome / Electron の同一条件での追試

Chrome 159.0.8154.59（旧試験の 154 とは異なる）と Electron 45.7.0 / Chromium 156.0.8078.129。両者で同じ合成ページと AXPress を使い、主画面上の窓の矩形と順序を確認した。

| 条件 | Chrome | Electron |
|---|---|---|
| A が B を覆った状態で同一タブのリンクを AXPress | 3/3 遷移し、A が自身への Return まで「か」を未確定のまま維持。 | 3/3、同左。 |
| 隣接配置で `target="_blank"` を AXPress | B のタブとして遷移、A は blur・変換終了。1 回で打ち切り。 | B を opener とする別窓に遷移、A は blur・変換終了。1 回で打ち切り。 |
| `--process-per-site`、同一タブ | 3/3 で遷移・変換維持。A/B の renderer PID は未確認。 | 3/3 で遷移・変換維持。各試行で A/B が同じ renderer PID であることを確認。既定条件では別 PID。 |

したがって、Chrome でも同一タブ遷移で変換を維持できる。旧試験の失敗は有効な観測だが、バージョンのみを変えた比較はしておらず、失敗原因は未特定。Electron でも新規窓が開く経路では失敗したため、Chrome のアドレス欄やタブバーはその失敗に必須ではない。同じ Chromium バージョンではなく、`NSTextInputContext`・TSM の内部動作は計測していない。遮蔽条件では DOM の composition イベントに加え、AX 窓・フォーカス要素、CG 窓順、入力ソースと候補窓の外部指標をサンプルした（試行ごとの最大間隔 14.97–23.47 ms）。AX 選択範囲は取得できたが marked range と候補窓は観測されなかった。別の Electron 隣接試行では DOM で変換を維持したが、AX フォーカス要素の変更通知を 1 件観測。直接の AppKit キー窓・first responder やサンプル間の変化は未検証。

### アプリ横断・表示の追試

- **異種アプリ**：Chrome A → SwiftUI B、Electron A → SwiftUI B、SwiftUI A → Electron B は各 1 回、B のボタンが動作し A の変換が維持された。各系列の次の試行は IME 準備で失敗し、3 回の再現条件は未達。Safari は新規窓設定または Web AX ノード取得で止まり、Finder / TextEdit は合成窓・エディタの AX 解決で止まった。これらは入力配送や IME への影響を判定できる試行ではない。
- **3 つの B を共有仮想画面に 1 px ずつ重ね、A で覆う**：3/3 試行、すべての窓で 10.83–11.22 秒、各 18–19 枚の時計がすべて異なり、各窓の AX クリック後のマーカーも持続。Space は全窓で不変、主画面側の交差矩形は A の背面に収まった。測定は IME なしで、キャプチャは窓ごとのラウンドロビン。
- **主画面に 40 px を残して浮動パネルで覆う**：矩形・窓順上の遮蔽は成立したが、AX 移動で B の Space が `[1]` → `[163]` に変わり、A のフォーカスも失われたため打ち切り。ライブ取得は未判定。目視なし。

[追試のログ](evidence/controlled-ime-and-display.tar.gz)

## IME 中の 3 窓キャプチャと新規窓

- **3 つの Chrome B を共有仮想画面に 1 px ずつ重ね、A の背面で撮影**：日本語入力ソースを試行前に準備した系列で **3/3**。A の「か」が未確定になってから各窓を 11.02–11.09 秒、18–19 枚ずつラウンドロビン取得。全フレームで時計が変わり、個別の AX クリック後のマーカーも持続。A は自身への Return まで変換を維持し、DOM フォーカス、サンプル上の AX 窓フォーカス・前面 PID・ポインタ・全窓の順序・矩形と B の Space は変化なし。入力ソースを試行ごとに有効化した先行系列は 2/3。残り 1 回は `ka` が通常入力になり、変換・撮影を開始していない。AppKit のキー変更は Chrome 内で直接監視していない。遮蔽は矩形・窓順で判定し、目視なし。
- **自作 AppKit/SwiftUI fixture**：A が変換中、同一 PID の B の AX ボタンから別窓を生成。下表の「維持」は A のキー窓・first responder・marked text が保たれ、A への Return で「か」が確定したことを示す。

| 新規窓の出し方 | A の結果 | 新規窓の順序 |
|---|---|---|
| `orderBack` / `order(.below, relativeTo: A)` | それぞれ 3/3 維持 | A の背面 |
| `orderFront` / nonactivating `NSPanel.orderFront` | それぞれ 3/3 維持 | A の前面。IME は維持できても人間側を遮蔽し得る |
| `makeKeyAndOrderFront` | 1 回で A がキーを喪失。元のフィールドエディタには marked text が残ったが、A 宛ての Return はガードが拒否 | A の前面 |

同一アプリのキー窓交代は明示的な AppKit 呼び出しで再現できた。ただし交代だけで各アプリの IME が確定するとは言えない。fixture では marked text が残り、Chrome/Electron の DOM で観測した変換終了とは異なる。

| 回避策 | 結果 |
|---|---|
| 最後に閉じた窓の位置を再利用 | Chrome：1 px の B を閉じて File → New Window を実行しても、新規窓は主画面で仮想画面との重なり 0 px。A は blur・変換終了。既報の仮想画面上の Restore Window は位置を復元しても A のフォーカスを奪った。 |
| Electron で生成時に x = -1 を指定 | 合成アプリの popup に明示座標を渡したが、実測 x = 0。popup にフォーカスが移り、A は blur・変換終了。自動の最終位置復元ではなく、生成オプションの試験。真に 1 px で生成できた場合の効果は未判定。 |
| 外から A に窓限定の `SLPSPostEventRecordTo` | fixture の新規窓通知を受けて送信。戻り値 0 でも A の resign は先に発生し、B がキーのまま。never-steal ではないため打ち切り。 |
| `SLPSStealKeyFocusOnConnection` | A と B は同一接続。A だけを指定できる署名・動作を確認できず、推測で呼ばなかった。 |
| B の既存タブを使う | 同一タブの既報 AXPress は両ブラウザで各 3/3。`target="_blank"` の汎用上書きではない。AXURL を Chrome のアドレス欄に設定・読み戻しできるが、Go／AXConfirm が公開されず、遷移は未成立。 |

アプリ横断：Safari の cross-app では B 用の Safari 窓を作らず、A の localhost ページを直接開いた。ページの ready は確認できたが、Web AX に Human draft がなく停止。Finder / TextEdit は前回の合成窓・エディタ解決の失敗を見直したが、既存ウィンドウに触らず短時間で解決できる経路を確認できず、再試行していない。

[IME キャプチャ・新規窓の試行ログ](evidence/ime-window-creation.tar.gz)

## 再現

隔離 VM で、`run.sh` と PoC のネイティブヘルパーを用意してから実行する。追試は成功条件を最大 3 回測定し、明確な失敗で打ち切る。アーカイブにブラウザのプロファイルは含めない。

```sh
python3 profile_probe.py .work/profile-repro --isolated-synthetic-vm
python3 workspace_probe.py .work/workspace-repro route stale shared-file ax ime-return --isolated-synthetic-vm
python3 same_probe.py .work/wheel-repro wheel-sweep --isolated-synthetic-vm
(cd ../concurrent-window-control && bash takeover.sh .work/straddle-repro --runtime-ax --background-ax straddle --allow-synthetic-hid --reps 3)
(cd ../concurrent-window-control && python3 overlap_lab.py .work/overlap-repro --isolated-synthetic-vm)
(cd ../concurrent-window-control && python3 overlap_lab.py .work/three-repro --multiple --isolated-synthetic-vm)
(cd ../concurrent-window-control && python3 ime_matrix.py .work/chrome-link-repro --browser chrome --covered --isolated-synthetic-vm)
(cd ../concurrent-window-control && python3 overlap_lab.py .work/three-ime-repro --multiple --ime --isolated-synthetic-vm)
(cd ../concurrent-window-control && swiftc -swift-version 6 Common.swift ChromeSkyLight.swift IMEFixture.swift -o .work/ime-fixture && python3 ime_matrix.py .work/window-creation-repro --window-creation --isolated-synthetic-vm)
```

[試行ログ](evidence/workspace-status.tar.gz)

## 維持する制約

ユーザーは Agent Desktop の別 GUI セッションを試した上で、現在の macOS ユーザー・普段のアプリ・ログイン状態をそのまま使うことを要求している。別 GUI ログイン／別ユーザーへの移行は検討対象外。プロファイル複製は自動化してもローカル作業が分岐し、安全に書き戻せない現状では不合格。同じプロファイル・インスタンスを優先し、現在の GUI 内で窓単位の入力配送とウィンドウ生成を分けて探索する。
