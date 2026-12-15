# 同一 Chrome の背面 AX：IME と画面更新の追試

[続報：仮想画面上でのライブ更新と、リンク・ドラッグの切り分け](CAPTURE-SWEEP.md)。

隔離 macOS VM・同一ユーザー・Chrome の単一の使い捨てプロファイルとブラウザー PID・合成入力。純正 Skydive / Codex Computer Use は VM では試さない。

## AX の陽性対照

`takeover.sh --runtime-ax --inputs ax` の通常起動（`--force-renderer-accessibility` なし）で、アプリのみに `AXEnhancedUserInterface` を要求。3/3 で戻り値 `-25208`、読み戻し true、B の WebArea は要求前なし → 約 2.08 秒後に取得。従来の `same_probe` は B 窓にも要求し、約 1 秒しかポーリングせず、初期窓サイズ・ページ・窓配置も異なる。両方とも新規の単一プロファイルで、強制 AX フラグは旧ハーネスの操作条件だけで使っていた。**旧ハーネスのポーリング回数だけを 12 → 45 に延ばすと、同じページ・起動条件・仮想画面配置で WebArea、入力欄、検索ボタンが 3/3 出現**。A は全回で変換を保ち、自分宛て Return で確定した。窓側の戻り値は `-25205`、アプリ側は `-25208` のまま。ポーリング延長がこの構成で十分であり、他の条件変更が必要だった証拠はない。

## 優先順位と打ち切り

| 順位／層 | 結果と次 |
|---|---|
| 1. AX の窓単位の意味操作 | 主画面上で A に完全に隠れた同一 PID の B に対して、クリック・`AXValue` の日本語入力（trusted DOM input も発火）・検索ボタン `AXPress` は各 **3/3**。A の未確定「か」は自身への Return まで **3/3** 維持。AX フォーカス、前面 PID、窓順、ポインタ、DOM 窓位置とサイズに観測上の変化なし。**この操作範囲のみ never-steal**。 `AXScrollToVisible` は全回成功値だが DOM のスクロールは **2/3**、残り 1 回は変化なし。信頼性未達。 |
| 2. 同じ位置のまま窓キャプチャ | ScreenCaptureKit の B 窓指定で各回 3 枚は得られたが、IME 中の 2 系列で各回、時計領域のハッシュは 1 種類のみ。IME なしで A が 48 字を入力する対照は、3/3 で各 3 種類。IME 中に時計領域が静止したのか窓全体が古いのか、また IME 自体が差を生んだかは未分離。次は時計と、クリックなどが作る別の持続的な画素変化を同時に測る。 |
| 3. AX リンク | `target="_blank"` の `AXPress` は **3/3** で B を opener とするページを B と同じ窓の矩形で開いた。前面 PID は同じまま B が A より前になり、A が blur → 変換終了 **3/3**。復元はせず、never-steal でも brief-steal でもない。 |
| 4. AX パラメーター付き挿入 | WebArea と入力欄の両方に `AXReplaceRangeWithText` は列挙され、`AXInsertText` は列挙なし。B の空欄に長さ 0 の範囲指定で `sample1` を要求し、**3/3** で成功値にもかかわらず AXValue・DOM・input に変化なし。この呼び出しの試験を打ち切り。 |
| 5. AppKit のイベント種別 | fixture 内の `postEvent:` では B 番号付き ApplicationDefined (15) が非キー B の `sendEvent:` まで **3/3** 到達。SystemDefined (14) はアプリまでで、観測対象の窓には **0/3**。外部配送やキー変換ではなく、非キー窓番号を採用する種別が存在する対照。 |
| 6. SkyLight の接続フォーカス | 実行時に `SLSSetKeyWindow`、`CGSSetKeyWindow`、`SLPSSetKeyWindow` は解決不可。 `SLPSStealKeyFocusOnConnection` は存在するが窓指定・AppKit の keyWindow との連動は不明。推測で接続のフォーカスを操作せず、前回の fixture の窓限定レコードと private-source キー（keyboard type 40）では A に届いた結果を再利用。マウスの tablet subtype はキーの宛先を持つ公開 API ではないため別送しなかった。 |
| 7. TSM 文書 | HIToolbox で `TSMSendMessageToUIServer` は解決不可。 `ActivateTSMDocument` はシンボルがあるが SDK の公開宣言は 32-bit only。別プロセスから B の文書を取得する入口は未確認。私用 IPC の試行はしない。 |

## 再実行

`research/concurrent-window-control` で、隔離 VM の合成ページだけを使う。

```sh
bash takeover.sh .work/ax-repro --runtime-ax --inputs ax --allow-synthetic-hid --reps 3
bash takeover.sh .work/background-edit-repro --runtime-ax --background-ax editable --allow-synthetic-hid --reps 3
bash takeover.sh .work/background-link-repro --runtime-ax --background-ax link --allow-synthetic-hid --reps 3
python3 takeover_lab.py .work/background-capture-repro --runtime-ax --behind occluded --allow-synthetic-hid --reps 3
```

[生ログ](evidence/background-ax.tar.gz)。物理入力、画面の目視、一般アプリ、純正クライアント、全画素の鮮度は未検証。
