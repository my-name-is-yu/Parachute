# 人間と AI の同時操作 — 調査まとめ

**結論：人間に実カーソルを残す P を標準にし、Skydive 相当の S は互換経路として残す。** VM では、人間起点の Chrome 選択・hover・pointer capture と Chrome／TextEdit のスクロールは、P で観測できた軌跡が単独時と同等。S は人間側のウィンドウ外へ warp するたびに Chrome の追跡が乱れ、同一ディスプレイ内でも起きた。復元を速めても解消せず、同じ macOS GUI セッション内に独立したネイティブポインタを二つ作れたわけではない。

| 操作 | 人間はネイティブ、AI は対象指定 | アプリ内・意味ベースの代替 | 実カーソル譲渡 |
|---|---|---|---|
| 選択・hover・捕捉 | P の Chrome イベント列は単独と一致。TextEdit の選択とスクロールは AX の途中サンプルが一致 | CSS hover とネイティブ tooltip は別。AX は個々の入力イベントを記録しない | 途切れない hover には **warp を送らない** |
| 人間起点のアプリ間 DnD | Finder → Chrome／TextEdit は H/P/S で各 **3/3** 完了。P はカーソル変位なし。Finder／TextEdit の内部軌跡までは未確認 | TextEdit の AX はパス挿入を確認（ファイル内容の取り込みではない） | 人間は実カーソルを保持 |
| AI 起点のアプリ間 DnD | VM の所有 proxy 内で LLDB による CoreDrag の位置・押下の上書きで、Chrome の正確な OS ドロップと TextEdit のパス挿入が単独・人間 hover 同時とも各 **3/3**。Chrome の人間 hover は **9/10/10**（単独各 **11/11**）。Finder の正確なコピーは no-warp 単独 **1/2**、同時 **0/2**（有効試行） | CDP、AX 書き込み、直接ファイルコピーは OS drag とは別 | Phase 18 の単独 native は Chrome／TextEdit 各 **3/3**。Finder は有効 **0/1**（準備失敗 2 件） |
| メニュー | Chrome のコンテキストメニューは対象指定で **3/3** 開いた。項目選択とシステムメニューは未検証 | 検証済み AX action がある場合のみ意味ベースで実行 | 未対応メニューは境界で譲渡 |
| スクロール・ウィンドウ移動 | 実デバイスの慣性・加速・ウィンドウ追従は未検証 | 注入可能な fixture の phase/momentum 配送、AX による最終位置の読戻しは実証 | システム所有ジェスチャにはネイティブを優先 |

**OSS の選択肢：** 第一候補は人間のネイティブ入力を維持し、AI は warp しない協調 proxy、CDP、または結果を読戻せる対象指定操作を使う。OS がカーソルを必要とする操作は人間のボタン解放後まで待つ。両者に任意のネイティブ操作が同時に必要なら、別 GUI セッション／VM を比較基準とする。hardening の解除・SIP/AMFI 無効化・stock Skydive の停止経路変更を前提にしない。

**未解決：** LLDB と特定の OS ビルドに依存しない配布可能な no-warp DnD、Finder の再現性、二つのネイティブドラッグの同時実行、実機のトラックパッド／マウス、Retina とディスプレイ境界、IME と tooltip の連続性、stock Skydive との共存。実機では純正 Skydive を観察するだけで、停止経路には触れない。[比較・再現](COMPARISON.md) · [設計](ARCHITECTURE.md) · [実機チェックリスト](REAL-MAC-CHECKLIST.md)
