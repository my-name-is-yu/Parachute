# 汎用ウィンドウ代理 — AX PoC

「macOSをどうハックすれば、従来想定されていなかった操作体験を実現できるか、という観点で研究してほしいです。」

対象を別プロセスの非キーパネルに映す研究用プロトタイプ。ライブ映像の測定は [チェックポイント 3](CHECKPOINT-3.md)、実機で試す手順と限界は [チェックポイント 4](CHECKPOINT-4.md)。純正 Skydive/Codex は未検証。

[研究報告・最終ホールドアウト評価](REPORT.md)

```sh
# 隔離 GUI のみ。アクセシビリティ権限を通常の方法で許可する。
cd research/proxy-window
bash build.sh
.work/proxy WINDOW_ID                       # Ctrl-C で閉じる
.work/client find PROXY_PID AXButton LABEL   # 別プロセスとして実行
.work/client press PROXY_PID AXButton LABEL
.work/client hit PROXY_PID AXButton LABEL    # AX 位置の照合後にクリック相当の AXPress
```

`WINDOW_ID` は CGWindowID。起動時に CG の PID と矩形を AXWindows と照合し、一意でなければ終了する。テストクライアントの `wid PID TITLE` を使う場合、ウィンドウ名が見える画面収録権限も必要になる場合がある。実データや資格情報を含む窓にはこの研究ビルドを使用しない。AX 値はクライアントに公開されるが、ログにはイベント種別・時刻・深さ・状態等だけを記録する。

## 再現

以前の `../concurrent-window-control` の `.work/takeover` が必要（未ビルドなら同ディレクトリで `bash takeover.sh --help`）。隔離 VM で他の入力を止め、一度に一つだけ実行する。Safari/TextEdit は起動済みなら試験を拒否する。

```sh
python3 smoke.py .work/regression
python3 smoke.py .work/regression-occluded --occluded
python3 heldout.py .work/eval-chrome chrome
python3 heldout.py .work/eval-safari safari
python3 heldout.py .work/eval-textedit textedit
```

評価専用のフォームは Proxy 実装・先行 fixture での開発後に書き、代理の実装にはフォームの名前や構造を一切渡さない。評価側クライアントだけが対象アクションを指定する。動的ボタンの名前の末尾はページ起動ごとに変わる。TextEdit も開発中には使わず、合成文書だけで評価する。Finder/実 React/Electron/外部サイトはまだ評価していない。

## 構成

```mermaid
flowchart LR
    C[別プロセスの AX クライアント] --> P[非キー NSPanel]
    P --> T[遅延展開した NSAccessibilityElement]
    P --> H[窓内の独自ヒットテスト]
    H --> T
    T --> G[窓・所属・フォーカス照合]
    G --> O[元の窓の AX 要素]
    O --> D[AXObserver と要求時の差分]
    D --> T
    U[人間の HID] --> A[元のフォーカス窓]
```

- `Proxy.m`: AXRole/Subrole、Title/Description、値、Enabled、親子、矩形・選択を代理要素から露出。枝は要求時のみ展開し、同一の元要素に対する代理オブジェクトを再利用する。変更通知を受けた枝と、350ms が経過した枝を次の要求で更新する。対応する AX アクションと書き込み可能な属性だけを中継する。セキュアフィールドの値・選択は露出しない。
- `Client.m`: 外部から要素を探し、値設定・AXPress を実行。座標テストでは取得した代理要素の位置を代理 PID 宛てにヒットテストし、返った要素の同一性を検査する。
- 独自ヒットテストは対象窓ツリーだけを見て、Window/WebArea/ScrollArea でクリップする。親子が重なる場合は子、同階層など複数の枝の候補が残る場合は拒否する。論理ポイントを軸ごとにスケールし、AX の上向き・下向き座標系を変換する。AX にない描画、AX の枝外のポップアップ、実際のペイント順は復元できない。
- ツリーの深さ・枝数・要素数と、ヒットテストの走査量を制限する。巨大ツリーを最後までページングするものではない。移動・リサイズへの変換は次回読み出し時の矩形を使うが、混在 DPI/別画面や移動中の描画同期は未測定。

[チェックポイント 1 の結果](RESULTS.md) · [チェックポイント 2 の結果](CHECKPOINT-2.md)

## チェックポイント 2: 入力の受信と中継を別々に測る

```sh
bash reproduce-2.sh .work/checkpoint-2 --allow-synthetic-hid
```

隔離 GUI のみ。合成 HID の対照は意図的にポインタを移動して戻す。Canvas の HID 校正では人間役の入力を行わない。各ケースの破壊的でない試験用データとイベント種別のみを記録する。局所的な試験では `matrix.py OUT first|no-first|bridge|origin ROUTE OP` と `heldout.py OUT safari --text-method METHOD` を使える。AX、AppKit アプリ／ウィンドウ／ビュー、元アプリの DOM、A の受信を異なるログで採点する。

- `--pass-through` と `--native-hit` は独立した対照。後者はパネルの AX ヒットテストを AppKit 既定に戻すが、子のビューには独自の対象窓ヒットテストを残す。
- `--test-input` は代理と元アプリの動作が別であることを調べるための実験モード。通常の AX 専用起動では座標クリックの中継を起動しない。
- `--app-click` は合成テストのタグとウィンドウ識別を確認する実験モードで、純正 Skydive の入力を受け付けるという意味ではない。
- `Events.m` は試験対象の特定 PID／CGWindowID／タイトルと前面 PID を検証して少量の合成イベントを送る。SkyLight 版は `SLEventPostToPid` とローカル座標を使用し、疑似フォーカスや primer は送らない。デフォルトの代理中継には組み込んでいない。
