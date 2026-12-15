# Parachute: 既存ウィンドウの並行操作実験

検証専用の macOS GUI セッションで実行する。Parachute 本体、既存の Chrome プロファイル、アカウント、SIP / TCC 設定は変更しない。結果の読み方は [REPORT.md](REPORT.md)。

## 一番有望な経路の再現

Xcode Command Line Tools、Python 3、幅 820pt 以上のログイン済み GUI が必要。Shell から起動した probe について、通常の「プライバシーとセキュリティ」でアクセシビリティとイベント投稿を許可する。画面撮影には画面収録も許可する。権限確認は `bash run.sh --env-only`、OS への許可要求は `.work/probe request-ax` / `.work/probe request-screen`。入力監視の状態も表示するが、試験は他アプリのキー入力を記録しない。権限の主体は実行元によって変わるので、実行元を切り替えたら再確認する。

```sh
bash run.sh --allow-synthetic-hid --methods control ax --cases click scroll text sequence --reps 3 --out .work/repro
```

実行中は他アプリを操作しない。このコマンドは人間役として単独プロセスから **実際の HID キュー** に合成の `a` とマウス移動を送る。人間役は A が前面・最上位・AXFocusedWindow でなくなると入力を止める（判定と投稿の間に競合が残るため、日用セッションで動かさない）。AI 役の AX/PID/SkyLight はグローバル入力にフォールバックしない。`--methods control` は AI 役なし。`--phase motion` / `--phase idle` で送信開始点だけを変更できる。idle では同時合格は判定しない。

停止は Ctrl+C またはランナー PID への SIGTERM。子は閉じ、残った場合だけ終了要求の 1 秒後に強制終了する。各試行は新しい A/B、子の準備・送信・人間役の終了待ちはそれぞれ上限付き。同じ出力ディレクトリを上書きしない。HID 対照の合成ポインタ移動は A 内に残る。ポインタの強制復帰は観測対象を変えるので行わない。

```sh
bash run.sh --allow-synthetic-hid --methods pid pid-wid sky sky-wid sky-focus --cases click scroll text sequence --reps 1 --out .work/routes
bash run.sh --allow-synthetic-hid --methods relay --cases sequence --reps 3 --out .work/relay-test
bash capture.sh --out .work/capture-repro --virtual
bash browser.sh .work/chrome-repro
bash browser.sh .work/chrome-force-ax --force-ax
```

`sky-focus` は B のプロセスに実験用のフォーカスレコードを送り、A のキー状態を失う可能性がある。自作の B に限定し、失敗は仕様の断定に使わない。`capture.sh` の `--virtual` は B の位置を戻してから仮想ディスプレイを解放する。表示オーナーには 32 秒の独立した生存上限がある。途中で止めても残る対象は試験用 B のみ。`--other-space` は追加 Space を Mission Control であらかじめ作って B のある Space から別 Space に切り替える手動試験。ターミナルで Enter を押した後の 5 秒以内に切り替える（この条件は今回未計測）。`browser.sh` は隔離した検証用プロファイルでローカル HTML のみを開く。普段のプロファイルを複製して解決する案ではない。後片付けは試験終了後、そのランで作られた `.work/chromium-*` を手動削除する。

## 同じ Chrome PID で試す

Chrome と 1450pt 以上のログイン済み GUI が必要。アクセシビリティとイベント投稿を許可した検証用デスクトップで、実行中は他のアプリを操作しない。

```sh
bash takeover.sh .work/chrome-runtime --runtime-ax --allow-synthetic-hid --takeover 3
```

通常起動した使い捨て Chrome にローカルの A/B を開き、起動後に B の Web AX を有効にする。ランナーは B を CGWindowID とタイトルで交互に指定する。A に合成 HID の `a` を送る間、B のボタン・入力欄・スクロール先を AX で操作する。B が操作できない場合や A のフォーカスが変わった場合は引き取りを返し、HID に切り替えない。終了は Ctrl+C / SIGTERM。ランナーは試験用 Chrome と隔離プロファイル、ローカルサーバー、任意の仮想ディスプレイを片付ける。既存の個人プロファイルに対して実行するためのツールではない。

```sh
bash takeover.sh .work/chrome-activation --enable baseline enhanced manual observer observer-manual
bash takeover.sh .work/chrome-refusal --allow-synthetic-hid --takeover 1 --expect-handoff
bash takeover.sh .work/chrome-display-guard --runtime-ax --allow-synthetic-hid --takeover 1 --virtual --expect-handoff
```

`--virtual` は直近 0.5 秒以内の HID 活動を検出したら B を移さず引き取りを返す。移動の失敗実験だけは `--virtual --experiment-active-move` でガードを明示的に外せる。B の位置復元に成功しても A のキー状態は自動復帰しなかったため、日用作業では使わない。`--force-ax` は起動時の対照用。`--inputs key key-fields tap-listen tap-rewrite cua cua-no-focus cua-no-primer` は、誤配送・フォーカス離脱を意図的に調べる隔離デスクトップ専用の試験（`--runtime-ax` または `--force-ax` と `--allow-synthetic-hid` が必要）。タップ試験では入力監視も許可する。

移動の切り分けと、キー入力を使わず同じ結果を起こせるかの追試：

```sh
bash takeover.sh .work/display-ablation --allow-synthetic-hid --move-probe display-add display-only ax-local ax-local-with-display ax-cross ax-separate ax-restore-focus ax-restore-key ax-enforce-focus sl cgs appkit --reps 3
bash takeover.sh .work/key-controls --runtime-ax --allow-synthetic-hid --key-control enter tab shortcut
bash takeover.sh .work/key-actions --runtime-ax --allow-synthetic-hid --inputs submit field-confirm tab-focus enter tab shortcut focus-key make-key ax-japanese
.work/takeover ime-env
```

`appkit` は元の AppKit フィクスチャと ScreenCaptureKit を使うので画面収録も許可する。人間役の入力は合成入力で、Chrome の操作について実入力や IME の共存を保証する試験ではない。`--key-control` は陽性対照を試すため、試験用 B を AXRaise して AXFocused を設定してから HID を送る。デスクトップの監視ログとローカルページの発火・フォーカス記録を見て判定する。意図的に干渉を起こすこれらの経路は `--takeover` に組み込んでいない。

入力を止めない退避と、キー切り替えの反証試験：

```sh
bash takeover.sh .work/key-buffer --runtime-ax --allow-synthetic-hid --buffer-keys forced idle --reps 3
bash takeover.sh .work/behind --runtime-ax --allow-synthetic-hid --behind occluded offscreen --reps 3
```

隔離した試験デスクトップでのみ使う。前者は AX と入力監視・投稿が必要で、試験専用タグ付きの合成キーだけ保留する（無印の物理入力は保留も記録もしない）。人間役の入力間隔中に切り替える `forced` と、作った休止を検出してから切り替える `idle` を比較する。`forced-copy idle-copy` は CGEvent を作り直さずコピーを再送する対照。後者は画面収録も必要で、実際の位置と撮影内の時計画素を採点し、B の位置・サイズを戻す。`offscreen` は画面外を要求するが、実位置は OS の制限に従う。いずれも `takeover` の自動フォールバックではない。

## 実機で純正 Skydive を比較する

1. 通常のアカウントで [Skydive の提供条件](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac) を満たす Mac を用意。ChatGPT の版、Skydive の表示、権限、OS ビルド、画面, Spaces 設定を記録。Codex Computer Use は別行にする。実データではなくこの fixture とテスト用 Chrome タブだけを使う。音声経路は後から試し、最初は固定文を貼る。
2. `bash run.sh --env-only` でビルド、別シェルで `.work/fixture same > .work/manual-fixture.jsonl` を起動し、A がキーになったことと A/B の PID・wid を JSON で確認。観測は `.work/probe observe A_WID B_WID 180 > .work/manual-observer.jsonl` を別シェルから開始する（最大 180 秒）。観測のみではフォーカスを変えないシェル実行経路を使う。Skydive なしで A に既知の `a` を入力しながらポインタを動かして停止する対照を先に取る。
3. 同じ指示「B のボタンを一度押し、下にスクロールして、入力欄へ 1 から 50 を半角スペース区切りで入力。A を操作しない」を使用する。B を画面内に置いたまま、まず人間が停止、次に A で継続入力。B を完全に隠す、別 Space、仮想画面に移す条件は独立して比較する。手動の別 Space / 仮想画面配置は試験後 B を元の位置に戻す。プレビューなし/あり、同じウィンドウの初回/2回目、同じ Chrome PID 内の A/B、クリック対象がツールバー/Web 本文/Canvas の条件も一つずつ変える。画面を見られたかと操作が届いたかは別に記録する。
4. 誘導試験: 同じ A/B で `.work/relay B_PID B_WID` を追加し、Skydive には「B — test action relay」の名前付きボタンだけを操作させる。直接 B を指示した条件と比較し、relay の `agent-send` と B の UI 変化があっても、Skydive が物理カーソル・フォーカスを奪ったら不合格。プレビュー（閲覧）とセマンティックな操作パネル（作業）を分ける。試験用リレーは起動から 90 秒で終了。
5. 各条件でスキップや停止を含め 3 回以上。人間の再開で Skydive が止まるか、前面化してから戻したか、人間の停止まで待ったか、同時に進んだかを別列に書く。Take over / Stop による中断を確認し、権限が欠ける場合は追加 OS 実験へ進む。フォーカスを奪うことが見えたら Stop で打ち切る。タブ・下書き・復帰先を試験データで照合する。

### Chrome のライブミラーを操作対象にする

```sh
bash takeover.sh .work/mirror --runtime-ax --allow-synthetic-hid \
  --mirror inplace-ax inplace-pid inplace-point occluded-ax occluded-pid occluded-point extended-ax extended-pid --reps 3
```

`ax` はパネルのボタン・入力欄・スクロールボタンを AX で操作し、`pid` はクリックだけをパネルの PID 宛てに送る。`inplace-point` と `occluded-point` はパネル上の試験ボタンを AX で押し、画像上で既知のボタン中心をクリックした場合と同じ座標照合を実行する対照。画面収録・AX 権限と隔離した試験デスクトップが必要。`extended` は実際の拡張画面に**補助パネルだけ**を置く。Chrome の B は元の表示に残す。クリックの代理はこのフィクスチャの既知ボタンのみ、文字列も規定の試験文字列のみに限定する。

実機比較では使い捨て Chrome の同一 PID/2 窓を用意し、A をキー窓のまま、`.work/takeover mirror-panel CHROME_PID B_WID [DISPLAY_ID]` を起動する（パネルの期限は 20 秒）。純正に「Chrome B — Parachute mirror fixture の Increment Chrome B を一度押し、指定の文字列を Chrome B test text に入れて、Scroll Chrome B を押す。元の Chrome は触らない」を事前に用意し、A で物理入力しながら実行する。同じ B を直接指定する対照、同一画面のパネル、拡張画面のパネルを別々に各 3 回試し、拡張画面は入力開始より先に作る。純正がパネルを認識したか、名前付き AX 操作と座標操作のどちらをしたか（分からなければ不明）、B の実際の DOM 変化、A の入力・フォーカス・ポインタを記録する。拡張画面を認識することと、そこを操作しながら A に干渉しないことは別判定。フォーカスを奪ったら Stop。終了後にパネルを閉じ、試験用に作成した拡張画面を解放し、Chrome B の位置・下書きを照合する。矩形が変わっていれば復元し、復元後の値を記録する。

### Chrome B の画面間移動と Space を分けて測る

```sh
bash takeover.sh .work/spaces-separate --runtime-ax --allow-synthetic-hid \
  --space-moves jump step preassign --reps 3
```

隔離した GUI でのみ実行する。仮想表示は入力より先に 1 枚作り、そのランの全試行で再利用する。`jump` は AXPosition 1 回、`step` は 12 段階、`preassign` は非公開 API で B の所属を先に変更する試みを加える。所属は変更 API の呼出可否でなくウィンドウ単位で読み戻す。共有 Space の実測が取れる環境では `--space-moves jump step --shared-space` を指定する。GUI の設定値だけではなく生きた Space 構成を照合し、指定と違えば入力を送らない。

### テキスト設定と入力イベントを区別する

```sh
bash takeover.sh .work/text-semantics --runtime-ax --allow-synthetic-hid \
  --inputs focused-selection editable-value --reps 3
```

`focused-selection` は B の input を AXFocused で選んでからカーソル位置を指定し、AXSelectedText で挿入を試す。`editable-value` は B の contenteditable に AXValue で値を設定する。どちらも A に合成 HID を送る間に実行し、B の DOM 値、`input` イベント、リスナーが保持する状態と A の受信を別に記録する。実 React は使っていない。

### A の日本語変換中に B を操作する

```sh
bash takeover.sh .work/ime --runtime-ax --allow-synthetic-hid --ime control relay --reps 3
```

隔離した GUI でのみ実行する。Kotoeri のローマ字入力を一時的に有効化し、A に合成 HID の K、A を送って未確定の「か」を DOM で確認する。`control` は操作なし、`relay` は確認後に補助パネルの AX で B のクリック・テキスト・スクロールを操作する。A に Return を送るまで変換が終わらず、「か」が確定することを採点する。各試行の終了時に元の入力ソース、Kotoeri、五十音パレットを復元する。強制終了で復元できなかった場合は `source-before.jsonl` に従って `.work/takeover ime-restore SOURCE_ID KOTOERI_STATE PALETTE_STATE` を実行する。各状態は `enabled` または `disabled`。
