# 仮想ウィンドウ：目標仕様と現状

2026-12-15 の目標仕様に照らした判定。別 PID・別プロファイル・別 GUI セッションは手段であり、成功条件ではない。人間側が一瞬でも入力先を失えば失敗。以下の研究測定は隔離 VM の合成データ・自作の操作または計測ツールによる。

[同一 Chrome インスタンスでの入力追試と探索候補](SAME-INSTANCE.md)。純正クライアントの検証はユーザーが実機で行うため、VM では実施しない。

| 仕様の場面 | 現状 |
|---|---|
| 進捗を覗く | カメラ側は既存製品コードのプレビューを閉じても仮想ディスプレイの映像を維持する。アプリ側は SCK で背面・遮蔽・別 Space・仮想画面の映像を試験済みだが、最小化は 0 FPS。アプリを常時運用してプレビューを開閉する一連の体験は未検証。 |
| 途中から任せる（発展目標） | 同じ窓の選択、未保存の作業、スクロール位置を引き継ぎ、戻す一連の試験は未実施。 |
| カメラを見る | Mac と iPhone のカメラ映像を別々の仮想ディスプレイに出す現行コードはユーザー確認済み。プレビューを閉じた状態で、両映像を純正 Skydive が区別し文字の変化まで読む試験は、この VM では未実施。 |
| 同じアプリを使う | 別 PID の Chrome では Canvas・入力・保存まで部分成功。[同一 PID の Chrome](BACKGROUND-AX.md) では A が変換中でも、B のクリック・日本語入力・検索送信が AX で各 3/3。スクロールは 2/3、リンクを新規タブで開くと A が変換を失った。汎用のキー／マウス配送は未実証。 |
| 独自 UI | Chrome の Canvas の画素変化と、拡張画面の SCK 撮影を確認済み。純正クライアント自身によるドラッグ・取り消し・結果確認の通し試験は未実施。 |
| 別の窓が開く | 背面で開いた Chrome / TextEdit の保存パネルをサービス PID 宛てに操作し、厳密な保存名と内容を各 3/3 確認。Chrome の新規窓は仮想画面に出ても A のフォーカスを奪うので失敗。人間と AI が同じアプリで開く窓を自動で区別する仕組みは未実証。 |
| 対象がなくなる | Python 側の窓選択後に B を閉じ、ネイティブ側が `targetMatched:false` でクリックを拒否した試行を 1 回確認。A は 48 字を受け、マウス配送と key 離脱はなかった。他の試行では閉鎖確認に失敗し、再現性と他の窓への不配送は未実証。 |
| 普段の環境を使える | 下記の合成プロファイル／同じファイルの試験は利用可能性の確認。実際の認証、アプリ設定、未保存作業の共有は未検証。 |

## 純正クライアントの利用可否

VM は arm64、macOS 26.6.2。アプリ一覧・Spotlight に ChatGPT.app / Codex.app なし、PATH とグローバル npm に Codex CLI なし。公式デスクトップの DMG URL は HTTP 200（ダウンロード応答まで確認。未インストール）。[Skydive の提供条件](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac)は、Mac 版 ChatGPT に対象の Pro プランまたは Business Premium でサインインすること（地域条件あり）。[Codex のネイティブ Computer Use](https://openai.com/index/codex-for-almost-everything/) も ChatGPT ログインを案内しており、対象機能が有効なアカウント／ワークスペースと macOS の通常権限が必要。**Skydive、Codex Computer Use はどちらも操作試験未実施**。CLI で API キー認証が使えても、純正デスクトップのネイティブ配送経路を使える証拠はない。

[Responses API の computer tool](https://developers.openai.com/api/docs/guides/tools-computer-use) は、対応モデルへのアクセスがある API プロジェクト鍵で画像を返し、モデルが返す構造化アクションを PoC ソケットへ変換する代替実験に使える。入力を送るのは依然 Parachute 側なので純正クライアントの互換性試験にはならない。ログイン、API 呼び出し、権限変更は行っていない。

## 別 PID と日常の環境

同じユーザー・GUI セッション内で、終了した合成 Chrome プロファイルを同一 APFS ボリューム上で `cp -cR` し、ループバックの同じオリジンに A と B を接続。コピー元に暗号化 Cookie 行があり、その Cookie で B がサーバー文書を変更でき、A が変更を読めたのは最終系列 **2/3**。残り 1 回は seed 時点で Chrome の Keychain 参照が `-25293`（`errSecAuthFailed`）で失敗しており、B の復号だけが不安定という結論ではない。Cookie の平文や暗号文は抽出せず、暗号化行の有無とサーバー側で合成 Cookie が届いたかだけで採点した。

成功した 2 回では B が同じ初期 localStorage と IndexedDB を読めたが、B の更新は A に反映されず、B だけの URL 訪問履歴も A に現れなかった。サーバー上の変更とブラウザ内の変更は別。起動中のプロファイルのコピー、並行する DB を安全にマージする方式、実サービスの認証は未検証。プロファイル全体を上書きして戻すことは、A の並行変更を失うためマージではない。

TextEdit の `open -n` で同じファイルを 2 PID から開き、B で保存した文字列をディスクと両ウィンドウの文字数で確認できたのは最終系列 **1/3**。残り 2 回は B を前面にする試験準備に失敗。前面へ切り替えて採点したファイル共有の実験であり、無干渉な同時編集や競合解決の証明ではない。

## 現在の GUI での入力追試

- **同一 PID の AppKit フィクスチャ**：A が key の状態で B の窓番号を付けたアプリ内 `NSEvent` と raw fields 付き `SLEventPostToPid` は、全 3 回で `NSApplication.sendEvent:` に B の番号が届いたが、`keyDown:` は A のテキストビューに届いた。HID 対照、`CGEventPostToPid`、raw fields なしの `SLEventPostToPid` もすべて A に届いた。PID 宛ての試験キーは keyboard type 40 を指定したが、そのフィールドだけを変える比較や、`SLPSPostEventRecordTo` によるキー記録は未実施。AppKit でこの配送経路が不合格という結果であり、すべての同一 PID アプローチが不可能とは言えない。
- **Chrome の AX**：`AXManualAccessibility` を要求した背景試験では、3 回ともブラウザ側の AX ノードの一部は見えたが、ページの `AXWebArea` とテスト用検索ボタンを取得できなかった。外側のノードで `AXReplaceRangeWithText` が列挙されても、レンダラーから入力できる証拠にはならない。`AXInsertText`・ページ側の置換／`AXPress` は未判定。
- **A の日本語変換中に B に Return**：別 PID の Chrome A/B では **3/3**、B の合成フォームが送信され、A は自分に Return を送るまで未確定文字を保持した。比較時点で A の前面 PID・AX フォーカス・ポインタ・窓情報に変化はなく、A の DOM blur／compositionend もなかった。計測範囲で never-steal。物理入力・瞬間的な変化・同一 PID・B の独立 IME は未検証。

次の同一インスタンス試験では、既知の AX Web ノードが取得できる合成ページを陽性対照にし、同一 PID の B で `AXPress` や選択範囲付きテキスト操作が実際に DOM 状態を変えるか、A の変換・フォーカス・選択を保てるかを測る。AX が通っても Canvas や新規窓まで通るとは扱わない。一般入力については、B の窓番号が届いた後に A に振り分けられる境界を、イベントの発生源を固定して比較する。

## 再現

隔離 VM で、`run.sh` と PoC のネイティブヘルパーを用意してから実行する。各系列は 3 試行で、エラーも `result.json` に記録する。アーカイブにブラウザのプロファイルは含めない。

```sh
python3 profile_probe.py .work/profile-repro --isolated-synthetic-vm
python3 workspace_probe.py .work/workspace-repro route stale shared-file ax ime-return --isolated-synthetic-vm
```

[試行ログ](evidence/workspace-status.tar.gz)

## 維持する制約

ユーザーは Agent Desktop の別 GUI セッションを試した上で、現在の macOS ユーザー・普段のアプリ・ログイン状態をそのまま使うことを要求している。別 GUI ログイン／別ユーザーへの移行は検討対象外。プロファイル複製は自動化してもローカル作業が分岐し、安全に書き戻せない現状では不合格。同じプロファイル・インスタンスを優先し、現在の GUI 内で窓単位の入力配送とウィンドウ生成を分けて探索する。
