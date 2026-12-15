# 反証実験：別 PID・別画面・同一 GUI セッション

追試：[保存パネルのプロセス所有者、新規窓の前面遷移、確定済み日本語の配送](FOLLOWUP.md)。

**結論：別 PID と拡張画面では、入力の一部は分離できても、Chrome の無干渉操作全体は成立しなかった。** 改変していない Chrome B で Canvas と英字入力は成功したが、保存パネルの背面操作は完了せず、新規窓の生成と同じ区間に A がキーを失った。一度奪って戻す処理は使っていないため、これは「短時間奪って復元」の成功でもない。すべて自作ドライバで、純正 Skydive / Computer Use は未検証。

## 条件・再現

隔離された macOS VM の同一ログイン、TCC/SIP の無効化なし。B は一時的な合成プロファイルで起動した Chrome、または `open -n` が作った新規 TextEdit PID。先に仮想ディスプレイを接続し、B の初期窓を AXPosition で配置してから A を前面にした。全操作を AX に置き換えたわけではなく、AX は配置・状態計測にのみ使用。B は raw/window-targeted ポインタイベントと PID 宛てキーを受ける。モード 4 は B に合成フォーカスを送り、ポインタ操作には primer も使用。A は HID で 48 字を連続入力。前面 HID 対照は B を意図的に前面にし、A との同時性を採点しない。

```sh
cd research/ai-workspace
bash run.sh apps .work/chrome-fixture --isolated-synthetic-vm
bash run.sh apps .work/chrome-chrome --isolated-synthetic-vm --human chrome
bash run.sh apps .work/chrome-control --isolated-synthetic-vm --mode 0
bash run.sh apps .work/chrome-no-new --isolated-synthetic-vm --skip-new
bash run.sh apps .work/textedit --isolated-synthetic-vm --target textedit
bash run.sh .work/fixture-ablation --isolated-synthetic-vm --mode 3 --mode 4 --mode 5 --mode 6
for mode in 3 4 5 6; do
  bash run.sh apps ".work/chrome-drag-$mode" --isolated-synthetic-vm --drag-only --mode "$mode"
done
bash run.sh apps .work/ime-native --isolated-synthetic-vm --target ime
bash run.sh apps .work/ime-client --isolated-synthetic-vm --target ime-client
```

## Chrome

| 操作 | B 背景 / A AppKit fixture | B 背景 / A 別 PID Chrome | B 前面 HID |
|---|---:|---:|---:|
| Canvas: 完結したストローク、ドラッグ 2 区間以上、アルファ画素 >20 | 3/3 | 3/3 | 3/3 |
| 英字 5 字が `input` リスナーのモデルに反映 | 3/3 | 3/3 | 3/3 |
| Cmd+S: AX シートまたは保存窓出現 | 3/3 | 3/3 | 3/3 |
| ファイル名入力＋Return で対象 HTML を保存 | 0/3 | 0/3 | 3/3¹ |
| Cmd+N: 仮想ディスプレイ上に `New Tab` 窓生成 | 3/3 | 3/3 | 3/3 |
| A の 48 字完全一致・キー離脱なし | 0/3 | 0/3 | 対象外 |

¹ 初期採点の待ち時間では 2/3。終了後に 3 回すべてで `agent.html` と合成ページの内容を照合した。背景では 6 回すべてでシートが残り、ファイル生成なし。背景 AppKit fixture の 1 回はパネルへの対象照合違反で送信を拒否した。送信が通った他の試行でも保存は完遂しなかった。ステータス 0 は配送関数の成功で、ダイアログによる受理を意味しない。

全 6 回の A のキー離脱／DOM blur は Cmd+N 送信開始の 136–175 ms 後。受信した文字数は AppKit 32–33、Chrome 31–40。Canvas やシート表示の直後ではなかった。新規窓の生成に伴うキー状態変化が候補だが、ウィンドウ生成内部のどの動作かは未同定。Chrome の対照ページは React 本体でなく、DOM と `input` リスナーのモデルを別々に持つ最小 fixture。

反証対照として A=AppKit の系列から Cmd+N だけを省き、パネルへのファイル名・Return まで送った。A は **3/3** で 48 字完全一致・キー離脱なし、保存完了は依然 **0/3**。従って、保存パネル操作の失敗と A のキー離脱は別々に扱う。背面シートが受け付けるイベントを特定するには、ウィンドウ番号だけでなく、実際のファイル名フィールドの変更とシートのキー状態を別に観測する必要がある。

## TextEdit

| 操作／指標 | 別 PID の TextEdit B、A は AppKit |
|---|---:|
| ドラッグで 20 字選択 | 3/3 |
| 5 字で選択範囲を置換（文書 42 → 27 字） | 3/3 |
| Cmd+Z で元の 42 字と 20 字選択に復帰 | 3/3 |
| Cmd+S: 新規の合成文書に保存シート出現 | 3/3 |
| A が 48 字完全一致、キー離脱なし、前後状態一致 | 3/3 |

初回は A の前面照合で 1 回中止、操作まで到達した 2 回はすべて成功。初回の保存パネルに名前と Return を送った 2 回はシートが残った。TextEdit のファイル保存完了は未実証。追加試行では新規文書への保存シート出現までを採点した。Cmd+N は合成の未保存文書を用意するために使用。新規窓の初回位置は主画面になった例があり、TextEdit の表示先は常に仮想画面とは言えない。

## フォーカス／primer の切り分け

| raw routing に追加 | fixture 単クリック | fixture ドラッグ | Chrome ドラッグ |
|---|---:|---:|---:|
| なし（3） | 0/3 | 0/3 | 0/3 |
| 合成フォーカスのみ（5） | 0/3 | 3/3 | 0/3 |
| primer のみ（6） | 0/3 | 0/3 | 0/3 |
| 両方（4） | 3/3 | 3/3 | 3/3 |

fixture では単クリックには両方、ドラッグには合成フォーカスだけでも十分だった。同じ送信順序・対象アプリでの結果であり、アプリをまたいで普遍化しない。Chrome のドラッグ専用条件は保存・新規窓を送らない。全モードで A は 48 字完全一致で、キー離脱・レイアウト変化を観測しなかった。Chrome の「両方」最初の系列には B の AX 窓検出待ちで中止した 1 回を含む。待機を追加した系列は 3/3。A が 48 字を完全受信しても、観測しない瞬間にフォーカスやポインタが変化しなかったことまでは証明できない。

## 日本語 IME

| 操作／観測 | 実キーを Chrome B に送信 | 別 PID の AppKit fixture 内クライアント呼び出し |
|---|---:|---:|
| A の物理相当 HID で未確定の「か」を作成 | 3/3 | 3/3 |
| B の試験後も A が未確定のまま | 3/3 | 0/3 |
| A で最終的に「か」が確定 | 3/3（A 宛て Return 後） | 3/3（A 宛て Return より前） |
| B の未確定→確定 | 0/3（ASCII の `ka` がモデルに入った） | 3/3（同一プロセス内の明示呼び出し） |

Kotoeri の有効化と選択には TIS を使用した。Chrome B 宛て `k`, `a`, Return では DOM に composition イベントが出ず、A の composition は保たれた。A の前面 PID・フォーカス窓・ポインタは前後で一致したが、CG の A 窓一覧は変化した。個々の矩形の原因は特定しておらず、IME 試験での窓配置無干渉は主張しない。

非アクティブの fixture 内部から `NSTextInputContext.selectedKeyboardInputSource` をひらがなと異なる ABC に設定すると、TIS の現在ソースも ABC になり、A の未確定状態を保てなかった。従って、この設定を独立ソースの指定としては使えなかった。その後の `NSTextInputClient.setMarkedText`／`insertText` は B の標準 NSTextView で marked range と確定を確認したが、Kotoeri による独立変換でも、改変していない他プロセスを外部から操作した結果でもない。初期の AX 照合失敗や A の未確定開始失敗をログに残した。ABC と Kotoeri / 五十音パレットの有効状態は各試行後に復元。

**次の判定:** Chrome の新規窓やネイティブパネルに対してウィンドウ生成・モーダル入力・IME の境界を別々に調べる。操作全体の要件に対しては同一ログイン内の PID 分離だけに依存せず、別 GUI ログイン／WindowServer や、対応実機で macOS ゲスト内にエージェントとアプリを同居させる構成を比較する。純正ツールの対象発見・操作は別の試験が必要。物理入力と画面の目視は未検証。

[試行ログ（初期失敗を含む）](evidence/unmodified-routing.tar.gz)。合成プロファイル、ファイル本体、実ユーザー入力はアーカイブに含めない。
