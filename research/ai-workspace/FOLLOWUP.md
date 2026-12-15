# 別 PID 追試：保存、前面切替、確定日本語

次の追試では [保存名の完全置換と Save ボタンでの確定](FRONTING.md#保存名を置換しsave-ボタンで確定) を Chrome・TextEdit とも各 3/3 で確認した。

macOS VM、隔離した合成 Chrome プロファイル、別 PID の A/B、永続する拡張ディスプレイ、TCC/SIP は有効。前面 HID 対照と準備時の前面化は同時操作の成功に数えない。いずれも自作ドライバで、純正 Skydive / Computer Use、物理入力、画面の目視は未検証。

## Cmd+N：キー配送と前面切替は別

| Chrome B への操作（A も別 PID Chrome） | 結果 | A の観測 |
|---|---|---|
| 通常の合成フォーカス付き Cmd+N | 仮想画面に新規窓 3/3 | B が前面 3/3、A blur 3/3、各 9/48 字 |
| 合成 active レコードなし、対象窓指定の raw Cmd+N | 仮想画面に新規窓 3/3 | B が前面 3/3、A blur 3/3、各 9/48 字 |
| active レコードなし、B の窓指定 make-key レコードのみ＋raw Cmd+N | 仮想画面に新規窓 3/3 | B が前面 3/3、A blur 3/3、9–10/48 字 |
| File → New Window の AXPress | 仮想画面に新規窓 3/3 | B が前面 3/3、A blur 3/3、各 8/48 字 |
| 事前に作った New Tab 窓への Cmd+L | 新規窓生成なし、アドレス欄の試験文字列 0/3 | B が前面 3/3、A blur 3/3、各 8/48 字 |
| B の前面化を検知したら A を即座に復元 | 仮想画面に新規窓 3/3、A 前面へ復帰 3/3 | B が前面 3/3、A の 48 字完全一致 3/3、blur 1/3 |

観測器は `_SLPSGetFrontProcess` の PSN と PID、`NSWorkspaceDidActivateApplicationNotification`、A の DOM blur を同じ uptime 時計で記録した。通常 Cmd+N の各試行で B の activation 通知と SLPS の前面 PID が一致し、SLPS の B 観測は A の DOM blur より約 5.3–6.8 ms 先だった。A 側で計ったのはネイティブ resign ではなく DOM blur。合成 active を送らなくても、キーをまったく送らないメニュー AXPress でも再現したので、特定のドライバ経路が必要な条件ではない。Chrome が内部で `activate` / `makeKeyAndOrderFront` のどれを呼んだか、サーバーがどの要求で前面を移したかは未計測。

復元器は B を観測してから `_SLPSSetFrontProcessWithOptions` と A 宛てフォーカスレコードを一度だけ発行した。両戻り値は全回 0。連続する SLPS サンプルで B から A に戻るまで 12.25–13.67 ms。これは実測で **brief steal** であり、通知前の要求を遮断する機構ではない。48 字維持と無フォーカス離脱を同一視しない。新規窓なしの Cmd+L でも前面化したので、窓生成自体もこの症状の必要条件ではない。

対照として、事前に開いていた B の合成ページで英字を入力して Cmd+Z を送ると、DOM の `historyUndo` と空文字への復帰を 3/3 で確認した。A の 48 字も 3/3 で全一致し、B の前面化や A の blur は観測されなかった。文書内ショートカットとアプリのウィンドウ／アドレス欄操作は区別する必要がある。

## 保存：別サービスの窓を確認し、そこに配送

Chrome と TextEdit の両方で、Cmd+S 直後に **クライアント自身の `Save` と、完全に同じ矩形の `Open and Save Panel Service` 所有の `Save`** を観測。後者の PID はクライアントと異なり、実行ファイルは AppKit の `com.apple.appkit.xpc.openAndSavePanelService.xpc`。Chrome の保存をクライアント内だけで処理するという仮説はこのパネルには合わない。クライアント所有の行と、その背後のサービス所有行は同じ CGWindowID ではない。

**Chrome と TextEdit とも、Cmd+S 自体も背景で配送した場合、サービス宛てファイル名入力と Return で各 3/3 保存できた。** 合成名は置換でなく既定名に追記された（完全一致は両方 0/3）。HTML の合成タイトル／RTF の合成文書テキストとファイル名の試行固有トークンを確認した。A の 48 字とポインタの開始・終了位置は全 6 回で一致し、DOM blur と B の前面化は観測されなかった。これは復元処理を使わない経路だが、サンプル間より短い前面化まで否定するものではない。Return の後にはシートが閉じたため、Save ボタンを押しての確定は実証していない。

一方、前面 HID で開いてから A を前面に戻した準備対照では、最初のサービス宛てフィールドクリックの後、**Chrome / TextEdit 各 3/3 でクライアント B 自体が前面**になった。残りのイベントは前面 PID ガードで拒否し、対象ファイルは **各 0/3**。名前欄クリックの合成フォーカス／primer／実クリックのうちどの段階が前面化を引き起こしたかは分離していない。前面 HID 対照は Chrome HTML と TextEdit RTF を各 3/3 保存した。TextEdit は合成名のタイムスタンプを試行と照合し、`textutil` で文字列を復元して確認した（初期の大小文字区別付き採点は `Agent` を見逃していた）。

初回はシートを開くための編集フィールドへのクリックがなく、対象が出なかった。次の Chrome 系列ではリモート窓を発見したが、単独の CG 窓問い合わせで照合に失敗し配送前に拒否した。現在は保存シートに限り全一覧でも PID/WID/タイトルを照合する。初期のファイル採点は名前の完全置換しか認めず追記で作られたファイルを見逃した。修正版ではトークンを含む名前と合成内容を照合し、名前の完全一致は別に記録する。

配送経路自体の前面対照として、B が前面のままサービスに raw routing を行うと、Chrome / TextEdit 各 3/3 でファイルを書けた。両アプリとも名前は既定名への追記だった。この対照で A の連続入力は行わず、無干渉とは数えない。

## 確定済み日本語（IME を使わず B に配送）

| B | 方式 | A 作業中の結果 |
|---|---|---|
| Chrome | raw + 合成フォーカス、Unicode ペイロード | 3/3 でモデルが `日本語` と完全一致 |
| TextEdit | 同経路 | 実送信 3/3 で AX の文書値に `日本語`。全 6 試行中 3 回は A の Kotoeri 未確定状態が作れず送信前に中止 |
| Chrome / TextEdit | raw フィールドなし・合成フォーカスなしの SkyLight PID 宛て対照 | Chrome 0/2、TextEdit 1/1。別に未確定開始失敗がそれぞれ 1 回、2 回。複数の要因を同時に外しており、どの要因が必要かは未分離 |

`CGEventKeyboardSetUnicodeString` でテスト文字列を設定した。raw 経路で実送信した全 6 回、A の DOM で未確定の「か」を B 操作後も確認し、A へ Return を送って確定。送信時の前面 PID は A で、A の blur や早期確定を観測しなかった。瞬間的な前面切替を連続監視した判定ではない。また B に確定済み文字列を入れる方式であり、B に独立した変換候補や IME ができたわけではない。ABC と Kotoeri の状態は試行後に復元した。

## 再現

```sh
cd research/ai-workspace
bash run.sh followup .work/followup-restore restore --isolated-synthetic-vm
```

別の出力ディレクトリと variant を渡せば同じハーネスで各条件を既定 3 回実行する。前面対照と prepared 条件は意図的に前面化・ポインタ移動を行うので、隔離した VM で順番に動かす。生ログにプロファイル、保存ファイル本体、実ユーザー入力は含めない。

[生ログ](evidence/followup-routing.tar.gz)。`fu4-save-*` は修正後の採点。初期系列の `wrote` は当時の判定をそのまま残した。
