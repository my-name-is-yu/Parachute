# 新規窓の前面化：CLI と別 PID の反証

macOS 26.6.2 の隔離 VM、合成データ・自作ドライバ。A は主画面の AppKit fixture、B は別 PID。各条件 3 回。A のネイティブ `NSWindowDidResignKeyNotification`、`_SLPSGetFrontProcess`、`NSWorkspaceDidActivateApplicationNotification` を uptime で照合した。「奪わない」は観測範囲での判定であり、純正 Skydive や物理入力は測っていない。

| B の操作 | 新規窓 | A の入力・フォーカス |
|---|---|---|
| fixture、タイマーで plain `makeKeyAndOrderFront` | 仮想画面 3/3、呼出直後は B 非 active・新窓は非 key | 奪わない 3/3、48 字 |
| fixture、`orderFrontRegardless` | 仮想画面 3/3、呼出直後は非 key | 奪わない 3/3、48 字 |
| fixture、非協力の `NSApp.activate` ＋ `makeKeyAndOrderFront` | 仮想画面 3/3 | 奪わない 3/3、48 字 |
| fixture、A が先に `yieldActivationToApplication:`、B が `NSApp.activate` | 仮想画面 3/3 | 奪わない 3/3、48 字。A の yield 呼出は確認したが、この fixture 間で有効な引き渡しが成立したとは言えない |
| fixture、`activateIgnoringOtherApps:YES` ＋ `makeKeyAndOrderFront` | 仮想画面 3/3 | 前面化・A key 離脱 3/3、13 字。復元なし |
| fixture、背面 Cmd+N（合成フォーカス付き） | 仮想画面 3/3 | 奪わない 3/3、48 字。B は呼出前に自身を active と報告したが、SLPS 上は A |
| TextEdit、背面 Cmd+N | 3/3。A が主画面なら新窓も主画面 | 奪わない 3/3、48 字 |
| Script Editor、背面 Cmd+N | Untitled 3/3、全て主画面側 | 奪わない 3/3、48 字 |
| Preview、背面 Cmd+N（クリップボードを書き換えず実施） | 0/3。新規窓を作った場合の挙動は未判定 | 48 字維持は無操作の対照のみ |
| Chrome、背面 Cmd+N | 仮想画面 3/3 | 前面化・A key 離脱 3/3、6–7 字。復元なし |
| Chrome、A に対して先行 `_SLPSSetFrontProcessWithOptions(0x200)` 後に背面 Cmd+N | 仮想画面 3/3 | 先行呼び出しは 3/3 で 0。前面化・A key 離脱も 3/3、6–7 字 |
| TextEdit、同じ先行指定 | 主画面 3/3 | 奪わない 3/3。ただし先行指定なしでも同じ |

Chrome の A key 離脱通知は SLPS で B を観測した 5.68–16.90 ms 後（A が主画面の通常経路）。fixture の強制 activate 条件でも SLPS 前面化と A の離脱を観測したが、これは Chrome がその API を使う証拠ではない。plain の `makeKeyAndOrderFront` だけでは同じ症状を再現できず、未改変 TextEdit/Script Editor の新規窓でも再現しない。Chrome 固有のコード経路または状態には依存し得るが、Chrome だけで起こる OS 挙動ではない。

先行 SLPS 指定は A を継続的に固定せず、B の要求を事前に拒否する仕組みでもない。cua-driver の macOS `focus_guard.rs` → `focus_steal.rs` は activation 通知を観測して以前の PID を再アクティブ化する。これは前面遷移を禁止する WindowServer のフックではない。yabai の `event_loop.c` の `WINDOW_CREATED` はウィンドウ作成通知を受けてから配置・タイル化する。一部の他プロセス窓に対するタグ・順序変更は `osax/payload.m` にあるが、この VM では payload / SIP 変更を使わない。非改変の B に対する front 要求の deny/absorb は未実装・未実証。

TextEdit と fixture で追加の 3 回ずつ、新窓作成直後に窓限定の合成 make-key レコードを送り、その WID だけに `SLSOrderWindow` を実行した。6/6 でレコードの戻り値は 0、順序変更は 1000。A は 6/6 で 48 字を失わず、B の遷移もなかったが、もとから前面化しない条件での結果であり、外部からの key 状態付与や順序変更が成立した証拠ではない。初期 TextEdit 系列では A 自身が仮想画面を選んでいた。A を明示的に主画面に置くと新規 TextEdit 窓も主画面に出た。Chrome で既に発生する前面化は事後並べ替えで取り消せない。

A が主画面の TextEdit で、新規窓だけを AX で仮想画面に移すと 3/3 で配置でき、A は 48 字を維持した。その後の make-key レコードは 0、`SLSOrderWindow` は再び 1000。成功したのは、もともと前面化しない新窓の AX 移動。作成から移動まで一時的に主画面側に存在するため、「初めから独立した画面にだけ出現」とは異なる。

## 保存名を置換し、Save ボタンで確定

サービス PID 自身の AX ツリーでは名前欄を発見できなかった。そこで B の起点窓配下で、サービス窓内の名前欄と座標が一致する AXTextField を 1 個に絞り、`AXValue` を設定して読み戻した。確定は Return ではなく、サービスの PID/WID に raw click を送って **Save** ボタンを押した。初期の TextEdit 試行はウィンドウを絞らない AX 検索に失敗し、サービスに Cmd+A・文字を送っても追記だけだった。絞り込み後は Chrome HTML / TextEdit RTF を各 3 回、合成トークンのみのファイル名と内容で検証した。全 6 回で A は 48 字を維持し、blur や B の前面化は観測されなかった。

## CLI PoC

`poc.sh start` は仮想画面を保持し、LaunchServices で別インスタンス起動を試してから初期窓を AX で配置する。所有者のみ利用できる Unix ソケットで画面取得（ScreenCaptureKit）、窓一覧、クリック、ドラッグ、スクロール、確定 Unicode、キーを提供する。保存シートは別 PID のパネルに切り替える。これは別 GUI セッションでも、純正 Skydive の入力経路でもない。

Chrome デモでは Canvas のストローク、wheel、`日本語` のモデル値、パネル自動配送と HTML 保存を各 3/3 で確認した。A のキー離脱なし／入力 48 字の一致も 3/3、SCK の PNG は 3/3 で 1280×720。初期反復の起動・窓の照合失敗、および A の窓が仮想画面に乗って送信が拒否された結果も残した。デモでは既定名への追記を許す Return 確定を試し、名前の置換と Save ボタンは上の別試行で測った。

## 再現

```sh
bash run.sh fronting .work/fronting chrome chrome-preassert textedit textedit-preassert --isolated-synthetic-vm
bash run.sh followup .work/name-chrome save-button-chrome --isolated-synthetic-vm
bash poc-demo.sh .work/demo --isolated-synthetic-vm
```

[失敗を含む試行ログ](evidence/fronting-and-poc.tar.gz)。SCK の初期画面は最終デモ出力の `1/virtual.png` などで確認できる。デモ終了後は起動した Chrome PID が消え、アクティブ画面は 1 枚に戻った。
