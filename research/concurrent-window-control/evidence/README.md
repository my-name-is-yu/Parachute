# 実測の読み方

テスト文字と自作ウィンドウの観測のみ。含まれる PID / wid はそのランの一時 ID。外部観測とアプリ内のログは共に `CLOCK_UPTIME_RAW` ナノ秒。画像、他アプリのタイトル、アカウント情報は収録していない。

| 証拠 | 内容 |
|---|---|
| [matrix](matrix/summary.jsonl) | AI 役なし対照と同一 PID での操作単独・連続の初期測定。最終保護ガード追加前。後半は選別して variants に移した |
| [sequence](sequence/summary.jsonl) | 最終ガード付き直接 AX と補助パネル→AX とを比較、同一・別 PID 各 3 回 |
| [variants](variants/summary.jsonl) | 別 PID の公開 PID と SkyLight 経路。各操作単独/連続の探索 |
| [same-variants](same-variants/summary.jsonl) | 同一 PID のプライベート窓指定・フォーカスレコードの比較 |
| [motion](motion/summary.jsonl) / [idle](idle/summary.jsonl) | A の合成マウス移動中 / 停止後に開始 |
| [Chrome](browser/chrome-ax.jsonl) | 使い捨てプロファイル上の Chrome AX ツリーと AXManualAccessibility のテスト |
| [最初の撮影失敗](capture/front.jsonl) | ScreenCaptureKit を初期化せず起動した時の CGS アサーション |
| [撮影・仮想ディスプレイ](capture-final/virtual-window.jsonl) | 時計画素の鮮度、同一 B の移動・復元・表示廃棄 |
| [AX への依存を外した撮影](capture-retry/minimized.jsonl) | 最小化中を含む再試行。先行の [4 秒制限での中断](capture-confirmed/front.jsonl) は 1 枚だけ取得 |
| [最終ガード確認](final/summary.jsonl) | AI 役なし対照と直接 AX シーケンスを各 PID で再現 |
| [環境・Devin のポインタ経路](environment.txt) | コンソールの情報、ChatGPT DMG、画面操作前後の観測 |
| [Chrome 同一 PID 追試](chrome-takeover.tar.gz) | 通常起動後の AX 有効化、キー・PID タップ・cua クリック、takeover の成功と失敗。試行内の page.jsonl はテスト DOM、watch.jsonl は外部観測、agent.jsonl は操作、result.json は採点 |
| [表示とキー状態の切り分け](window-state-ablation.tar.gz) | 仮想画面の追加・画面内／画面間の移動、別 PID と AppKit の比較、SkyLight の負例、意味操作と直接キーの対照。 `external.jsonl`／`fixture.jsonl` は AppKit 内部、`page.jsonl` は Chrome の DOM、`watch.jsonl` は外部ポーリング。キーの本文は使い捨てフィクスチャの試験値のみ |
| [最終ラウンド](final-round.tar.gz) | `key-buffer-final/` と `key-buffer-fresh/` は合成キーのコピー再送と再構築、`behind-final/` は配置照合の初期失敗、`behind-cover/` は同一画面の完全遮蔽／大半を画面外へ退避、`final-round-regression/` は位置固定 AX の再検証。撮影は時計領域のハッシュのみ、キーは試験値のみ |
| [Chrome ミラーパネル](mirror-final.tar.gz) | `mirror-final/` は名前付き AX・補助 PID クリック・座標クリックの配置別比較、`mirror-hit/` は Chrome のアプリ AX を起点にした座標経路の追試、`mirror-initial/` と `mirror-round{2,3}/` は初期版の失敗を含む。`mirror-regression/` は直接 AX の対照。`mirror.jsonl` にパネル位置・時計領域ハッシュ・中継結果、`display-after.jsonl` に表示解放を記録 |
| [画面間移動と Space](spaces-followup.tar.gz) | `spaces-preference/` は設定変更後の実 Space 構成、`spaces-separate/` と `spaces-separate-final/` は別 Space での一括・段階・先行割り当ての初回と追試。`topology.jsonl` は表示ごとの現在の Space、`agent.jsonl` は対象窓の Space・矩形・フォーカス、`display-after.jsonl` は表示解放 |
| [日本語 IME 中の AX 中継](ime-followup.tar.gz) | `ime-run/` は初回の失敗を含む。`ime-final/` は選択後の待機を加えた再実験、`ime-palette/` は五十音パレットの復元も照合。DOM の変換イベントは `page.jsonl`、入力ソースの変更・復元は `source-{before,select,after}.jsonl`、B の中継は `mirror.jsonl` |
| [カーソル挿入と contenteditable](text-semantics.tar.gz) | `focused-selection-*/` と `editable-value-*/` の AX 戻り値（`agent.jsonl`）、DOM 値と入力イベント（`page.jsonl`）、A の受信と B の変更の採点（`result.json`） |

生トレース（成功・不成功・中断を含む）: [timeline.tar.gz](timeline.tar.gz)。展開は任意の作業ディレクトリで `tar -xzf /path/to/timeline.tar.gz`。A/B.jsonl はアプリ内部、human.jsonl は HID 送信役、agent-*.jsonl は入力方式、observer.jsonl は外部観測。補助パネルは relay.jsonl。matrix の中断試行は生トレースに含まれるがスコア表の分母には入れない。
