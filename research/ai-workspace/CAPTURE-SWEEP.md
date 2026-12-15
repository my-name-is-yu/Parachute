# 同一 Chrome：キャプチャ、リンク、ドラッグの追試

隔離 VM・同一ブラウザー PID・合成プロファイルと入力。A の未確定「か」、DOM、前面 PID、フォーカス窓、窓順、ポインタで判定。純正クライアントは未実施。

| 優先順 | 結果 |
|---|---|
| **1. 仮想ディスプレイ＋AX** | B を仮想画面に配置し、**変換開始前**に A を AXRaise。B の AX クリックで表示マーカーの色を変え、両フィルタ（SCWindow / B のみを含む SCDisplay）とも **3/3** で変化が持続、時計領域も各 3 枚で 3 種類。A は全回、自分への Return まで変換を維持（観測範囲では never-steal）。配置だけで A を戻さない対照は 3/3 で B がフォーカスを持ち、未送信。初期配置自体は無干渉といえない。 |
| **2. 主画面で完全遮蔽した窓の撮影** | AX クリック後に B の DOM カウントが変わっても、両フィルタでマーカー・時計とも同じハッシュ（有効 **2/2**、別の 1 回は IME 準備失敗）。フィルタ変更だけでは解消せず、原因を IME や SCK 本体と断定できない。 |
| **3. リンクを開く** | 既報の新規タブ AXPress は B を前に出した。リンクの `AXFocused=false` が成功値でも新規タブは有効 **2/2** で B を前に出し A が blur・変換終了。新規タブを作らないリンクも有効 **1/1** で A の変換が終了したが、サンプルでは A の前面順・フォーカスを保ち DOM blur なし。新規タブの前面化だけで全症状は説明できない。Chrome 内部の呼び出しは未計測。 |
| 4. リンク代替 | `AXShowMenu` は有効 1 回で成功値だが B が A より前に出たので、メニュー選択前に打ち切り。B のアドレス欄は `AXValue` を設定可能だが `AXConfirm` 非公開。書き込み・確定は未実施。AXPress に Cmd 修飾の引数はない。事後に順序を戻す方式は既に観測した変換終了を防げず、既報の外部 `SLSOrderWindow` も 1000 のため再試行しなかった。 |
| 5. Canvas の raw drag | B に mouseMoved → 合成 MouseEntered → tablet-point drag、両 window フィールド付き `SLEventPostToPid` をまとめて送信。Canvas の DOM 反応 **0/2**、A の blur・変換終了 **2/2**。別の 1 回は IME 準備失敗。各フィールドの単独効果と MouseEntered の受信は未確認。追加変種は打ち切り。 |
| 6. Chrome プロファイル分離 | [同バージョン Chromium の ProcessSingleton](https://github.com/chromium/chromium/blob/154.0.8037.93/chrome/browser/process_singleton_posix.cc#L761) は lock/socket/cookie を user-data-dir 直下に作り、既存インスタンスにコマンドラインを通知する。profile-directory は別 PID の分離にならない。ロックの削除・付け替えはせず、日常プロファイルをそのまま共有する安全な方法は未確認。 |

次は仮想画面上の B を **A が作業を始める前から**準備し、AX 操作と SCK の更新を継続する試験を優先する。A の作業中に新しく B を開く挙動とリンク・Canvas は別の未解決問題。キャプチャは画素領域の比較で、目視ではない。

`research/concurrent-window-control` で以下を実行。主画面は `fresh-main`、リンクの各対照は `ax-link-local`、`ax-link-unfocus`、`ax-link-menu`、`ax-omnibox-inventory`。

```sh
bash takeover.sh .work/fresh-repro --runtime-ax --background-ax fresh-virtual --allow-synthetic-hid --reps 3
```

`research/ai-workspace` で既存のヘルパーをビルド後：

```sh
python3 same_probe.py .work/drag-repro drag-sweep --isolated-synthetic-vm
```

[生ログ](evidence/capture-sweep.tar.gz)。
