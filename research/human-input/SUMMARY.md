# 人間と AI の同時操作 — 調査まとめ

**結論：アプリ内の操作状態は分離できるが、同じ macOS GUI セッション内に独立したネイティブポインタを二つ作れたわけではない。** Private CGEvent source は独自の押下状態を保持するが、未改造 AppKit は共有状態を参照した。HID tap はタグ付き合成ボタンを共有状態更新前に除外できる一方、別プロセスの明示的な warp は止められず、復元しても Chrome の hover が途切れた。

| 操作 | 人間はネイティブ、AI は対象指定 | アプリ内・意味ベースの代替 | 実カーソル譲渡 |
|---|---|---|---|
| 日本語ドラッグ選択と AI click | Chrome で正確な選択 **3/3**、選択中の proxy click **9/9** | Chromium/Electron の direct-hit、AppKit のキュー配送で実証 | 同時操作には不要 |
| Hover と AI drag | OS ウィンドウの遮りを避け、warp なしで全 **33/33**、hold 中 **30/30**、proxy drag **9/9**。warp ありでは V 座標で mouse-out **15 件** | Chromium/Electron/Firefox の direct-hit で実証。CSS hover とネイティブ tooltip は別 | 途切れない hover には譲渡より **warp を送らない** |
| DnD | Chrome の window-local 配送は **0/3**。イベント番号を揃えても、native 開始後に切り替えても **0/3** | Chrome の CDP destination で trusted DOM drop **3/3**。Finder・アプリ間の代替ではない | 試した OS drag には譲渡が必要。全体を native にすると **3/3** |
| メニュー | Chrome のコンテキストメニューは対象指定で **3/3** 開いた。項目選択とシステムメニューは未検証 | 検証済み AX action がある場合のみ意味ベースで実行 | 未対応メニューは境界で譲渡 |
| スクロール・ウィンドウ移動 | 実デバイスの慣性・加速・ウィンドウ追従は未検証 | 注入可能な fixture の phase/momentum 配送、AX による最終位置の読戻しは実証 | システム所有ジェスチャにはネイティブを優先 |

**OSS の選択肢：** 第一候補は人間のネイティブ入力を維持し、AI は warp しない協調 proxy、CDP、または結果を読戻せる対象指定操作を使う。OS がカーソルを必要とする操作は人間のボタン解放後まで待つ。両者に任意のネイティブ操作が同時に必要なら、別 GUI セッション／VM を比較基準とする。hardening の解除・SIP/AMFI 無効化・stock Skydive の停止経路変更を前提にしない。

**未解決：** 実機のトラックパッド／マウス、Retina とディスプレイ境界、IME と tooltip の連続性、Finder を含む DnD、stock Skydive との共存。VM の合成イベントは実機の証明ではない。[計測・再現](RESULTS.md) · [設計](ARCHITECTURE.md) · [実機チェックリスト](REAL-MAC-CHECKLIST.md)
