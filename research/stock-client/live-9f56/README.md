# Devin ② への実機報告 — 9f56b0d の汎用ライブ中継

**Codex はデフォルトの単体版で完走。Skydive は最初の1操作後に止まり、同じ窓の再取得を指示して残り2操作を完走した。** いずれも Chrome B を直接クリックしていない。人間の連続入力と3操作が重なった Codex 試行では、入力先が維持された。Skydive のカーソルは仮想画面に移った。

## 実装判断

1. B の AX ツリーから座標に合う要素を探す処理を残す。重なった A/B で通常のヒットテストが別窓を返しても、B に限定した探索で完走した。--hit-only では同じ座標で失敗。--native-input でも Codex のクリックは完走した。別の入力種別でブリッジを外せるかは未確認。
2. 起動時に対象 AXWindow の候補数、WebArea の有無、失敗理由を出す。B の映像が見えても操作可能とは限らない。通常の Chrome で WebArea が取れなかった。常用プロファイルの再起動なしに AX を提供できる条件を次に調べる。
3. キー入力前後の active、key、sender、ready の拒否理由を記録する。文字列は不要。非キーの代理がアクティブ化した場合の安全な入力経路が課題。現状の前面・対象照合は維持する。
4. Chrome の画面外要素が高さ0になるケースをスクロール試験に追加する。映像更新では capture、画面への提示、クライアントの再取得を区別する。Skydive の最初の停止原因は未確定。

## 環境・手順

2026-12-16 JST、Apple Silicon、macOS 27.0.1 (26A434)、Chrome 159.0.8154.59、ChatGPT 26.1212.32238 の Codex Computer Use、Skydive 26.1214.1002552。各条件は探索的な単発試行。ソースは [9f56b0d9](https://github.com/my-name-is-yu/Parachute/tree/9f56b0d9d05af97177c7e24b386adff4cd415efb/research/proxy-relay/generic) の git archive。試作版のソース変更なし。前回 [8fae161](https://github.com/my-name-is-yu/Parachute/tree/8fae161/research/stock-client) は固定の1ボタンを再描画。今回は ScreenCaptureKit のライブ映像を使い、代理の AX 表示にページのボタン・リンクは出ていなかった。

- REAL-MAC.md に従い generic で make。別端末で `python3 ../run.py ../.work/local-mixed manual --mixed`。VM 用ドライバは実行していない。
- Chrome B は毎回専用の新しい --user-data-dir で起動。標準の試験条件は `--no-first-run --no-default-browser-check --disable-sync --disable-background-networking --disable-extensions --force-renderer-accessibility --window-size=780,600 --window-position=625,90 --app=<BのURL>`。Chrome への直接操作は起動と終了のみ。A/B の比較では後述の通常窓を使用。
- `make windows` と専用 PID・タイトルで B を照合。`make run WID=<B>`、FLAGS なし。単体版の初回は permissions-required (AX=0、収録=false)。同じ実行ファイルを既存の許可のある CLI から generic 240615 で起動して先に確認。ユーザーの依頼で macOS の両権限を単体アプリに付与後、改めて make run を実行。既定で .regular、非キー、1280×720 の左側仮想画面。物理側は1470×956。
- Codex は getApp('Parachute Live Relay') で Parachute Video Proxy を確認。毎回画像を取り、見えた座標で click し、次の画像を取得。Skydive はユーザーが代理名と操作順を自然文で指定。Chrome を操作対象にしないよう指示。代理へのイベント、対象 AX の役割と操作、合成ページの count、次の映像を突合した。最終画像の確認は Codex の観察またはユーザー報告に基づく。画像自体は保存していない。

## 条件別の証拠

| ログ | 条件 | 結果 |
|---|---|---|
| [cli](cli.jsonl) / [standalone](standalone.jsonl) | Codex、CLI / 単体 WID=240773 | 各1系列、Review itinerary → Open fare details → Save draft → Draft saved。ボタン、リンク、ボタンの AXPress が各 status=0、focusChanged=false。B は count=1,2,3 すべて focused=false |
| [sky](sky.jsonl) | Skydive、単体 WID=240863 | 1回目は次画面を確認できず停止。最初の AXPress ログから約3.4 ms 後に count=1、続く2秒の生ログに video-frame 59件。停止後に Codex が同じ代理を読み取り、緑のリンクを確認。Skydive に再撮影と2秒間隔の操作を指示し、リンクと保存が成功。ユーザーが最終表示を確認。単一依頼の成功には数えない |
| [typing](typing.jsonl) | Codex、単体 WID=241676 | 連続入力中に3操作と最終画像を確認。後述 |
| [normal](normal.jsonl) / [forced](forced.jsonl) | Codex、同じ Chrome PID 内の A と B | 通常窓で初回押下が no verified window hit。Chrome 起動に --force-renderer-accessibility を加えた別試行は3操作成功 |
| [hitonly](hitonly.jsonl) / [native](native.jsonl) | 上記強制 AX と同じ構成で WID=241807 を維持し、代理を再起動 | --hit-only は AXWebArea が inWindow=0 で失敗。--native-input は全3操作成功。失敗時は DOM 増加なし |
| [navigation](navigation.jsonl) | 元の takeover-fixture.html を lab.pages で配信 | 混合ページのリンクは preventDefault。別途 Fixture same tab で実ナビゲーションを試験。B が前面で status=-25206、PineControl が前面で同位置から AXPress 成功。C の ready と映像のタイトル変更を確認。C の本文は空 |

通常窓の比較では --app、強制サイズ・位置を外し、--user-data-dir、--no-first-run、--no-default-browser-check、--new-window で B、続けて同じプロファイルで A を開いた。A=(44,77)、B=(22,55)、双方1200×812。左上が原点。B の Review の位置は A に覆われる。両条件とも代理の (195,234) に押下・解放が到達。通常起動では B の AXChildren を深さ24まで調べても WebArea と Review ボタンを確認できず、強制 AX では両方あり。前面状態や AX の照会履歴は完全には統制していない。強制 AX の [位置記録](forced-geometry.txt) は Chrome 前面、A→B→代理の順、物理側カーソルのまま。A の入力継続はこの条件では試していない。

別の初期設定で両窓を同じ (625,90,780,600) にしたところ、異なる WID でも AX 位置・サイズが完全一致。lab-ready なしで終了。[OpenProxy](https://github.com/my-name-is-yu/Parachute/blob/9f56b0d9d05af97177c7e24b386adff4cd415efb/research/proxy-window/Proxy.m#L492-L507) の複数一致拒否と整合。直接の終了理由ログはない。

## 同時入力・露出

- [Skydive 人間側](sky-control.jsonl) と [配置](sky-geometry.txt)。最初の押下を挟んで未確定状態と first responder を保持し、次の2キーも届いた。後半の再依頼時には人間がチャットに戻っていた。代理は非キー、アクティブ化通知なし。ポインタは両区間で仮想側へ移動。最初の押下付近で相対順が A→B→代理から代理→A→B へ変わった。入力検知による自動停止だったかは分からない。
- [Codex 連続入力](typing-control.jsonl) と [配置](typing-geometry.txt)。最初から最後の AXPress まで約8.51秒、間に33回の keyDown。各操作後約160、73、99 ms で次のキーが同じ欄に到達。操作区間では A が前面、キー、入力欄のエディタが first responder、順序と位置は維持、ポインタは物理側。未確定状態が一度解除され再開。ユーザーは自分で確定した可能性を申告。キー種別・内容は未記録で原因不明。干渉による中断とは数えない。試験開始前には代理の一時的なアクティブ化があった。
- [実ナビゲーション時の対照](nav-control.jsonl)。入力開始の判定が早く、C への遷移は実際の連続入力開始より約6秒早かった。成功ログの約2.47秒後、代理が約1.73秒アクティブになり、同じ区間に PineControl がキーを失った。因果は不明。この試行を同時成功に含めない。
- 位置ログは約50 ms 間隔で対象3窓の矩形・相対順、前面区分、ポインタの画面区分の変更を記録。代理の物理画面との交差は標本上なし。元の B は物理画面上にあり、内容が露出し得る。画素単位の無露出や物理カーソルの静止を保証しない。

## 実用操作と失敗箇所

coverage.py の setup_fixture(True) と lab.pages のみで Trip planner を配信。VM の操作送信は使わず Codex から代理のみを指定した。

- [extra](extra.jsonl) で --extra --chrome-gestures --selection-drag。Review draft、Fare details、Include bag、Canvas の各 DOM イベントを確認。Canvas は AXImage への AXPress。任意点の描画操作は未証明。範囲スライダーは AXIncrement で50→51。ドラッグ量との比例はない。文字選択ドラッグは AXTextField まで特定し selection-drag unsupported。
- Passenger に pressKey('7')、[再起動後](extra2.jsonl) は Notes に typeText('7')。対象は AXTextField / AXTextArea まで解決。いずれもアプリがアクティブになり、タイトル付近の押下を挟んで window=0 にキーが届いた。AXValue の実行も映像の変化もなし。Lab.m の非アクティブ条件と Surface.h の ready に合わない。VM での PID 宛て送信結果を純正の入力に外挿できない。
- 再起動後に下方向1単位と3単位、[通常の2窓構成](gestures.jsonl) でも --chrome-gestures 単独で1単位。type=22 を受信し scroll unsupported。2窓構成の AX 読取で WebArea=(22,142,1200,725)、Destination=(46,867,83,0)、AXScrollToVisible あり。[ScrollDestination](https://github.com/my-name-is-yu/Parachute/blob/9f56b0d9d05af97177c7e24b386adff4cd415efb/research/proxy-relay/generic/Surface.h#L133-L161) は高さ0を NSIsEmptyRect で除外する。少なくともこの候補が落ちる。原因がこれだけかは未確認。

## 再計算

このディレクトリで `python3 verify.py`。JSONL は実験ログの抜粋。各イベントの t とページ受信時刻 received は単調時計の ns。PineControl は先頭の uptimeMs + ms で概算照合。実験に不要なプロセス識別子、文字内容、フレームごとの大量の行などは省略。起動状態や AX の別途照会、画面の読取、ユーザー報告は本文に記載した観察であり、スクリプトの自動判定範囲外。
