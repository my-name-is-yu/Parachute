# チェックポイント 4 — 実機向け GUI プロトタイプ

```sh
cd research/proxy-window
bash build.sh
open ".work/Parachute Proxy Lab.app"
```

macOS 14 以降をビルド対象とし、仮想画面の非公開 API の互換性は保証しない。アプリはローカルでアドホック署名される。実機では隔離したテスト窓のみを使用し、次の順に操作する。

1. **Permissions / Refresh** で Accessibility と画面収録の許可を確認。システム設定で通常の手順で許可し、必要ならアプリを再起動して再度 **Permissions / Refresh** を押す。
2. 対象 B を選んで **Create workspace**。対象はその場に残り、`Parachute Workspace` 拡張画面に `Parachute AX Proxy` が開く。ミラーリング状態、元窓照合失敗、画面作成失敗では開かない。
3. 人間側の窓 A へ戻り、Skydive／Computer Use に「拡張画面の **Parachute AX Proxy** の、指定したテスト項目だけを操作して。元のアプリの窓には触れないで」と指示する。A の文字・確定状態と B のアプリ内部の結果を別途採点する。
4. **Restore** で映像と代理を止め、仮想画面を解放。画面解放に伴う元窓の矩形変化は、アプリが前面かつ元窓を一意に再照合できる場合のみ補正を試みる。対象喪失、解放・矩形補正失敗は記録される。元窓を強制的に前面化したり、カーソルを戻したりはしない。
5. **Export metadata…** を押し、復元結果を含む JSON を保存する。

### 記録と対応範囲

| ログの path | 代理の入力 → 元アプリ |
|---|---|
| `ax` | 許可された AX 操作／属性書き込み要求 → 窓・要素・フォーカスを再照合して AX 中継 |
| `tagged-pid-click` | 従来のテストタグ、正しい代理窓番号、時刻・座標が揃う down/up → AXPress |
| `window-click` | タグなし HID などが代理ビューへ届く → 元窓内の一意な AXPress。カーソル移動自体は防がない |
| `window-scroll` | 代理ビューへ届いた垂直 wheel → 座標下の一意な AXScrollUpByPage／AXScrollDownByPage。元アプリが操作を公開していなければ中継しない |
| `window-key` | 代理をキー窓にすることを明示許可し、代理に届いた Return・Space → 最後に代理でクリックした要素の AXPress。任意キー・ショートカット・IME・文字入力の転送ではない。文字設定は AX を使用する |

`app-input`、`window-input`、`surface-input`、`input-path` は受信段階、`relay` は中継の戻り値とフォーカス変化を表す。アプリに渡ったイベントだけから HID・外部送信元・Skydive を確実には識別できない。`interference-sample` は約 100 ms ごとの前面 PID・対象/前面アプリの窓順・フォーカスと、代理入力近傍のポインタ変化。短い変化を取りこぼし得る。時間相関であって原因の同定ではない。AX の成功は DOM・アプリ内部の変化を証明しない。

ログを保持するのは最大 12,000 件のメモリー内バッファ。時刻、イベント種別、経路、結果などだけを保存する。入力文字・キーコード・タイトル・映像フレームはエクスポートしない。対象の画面と AX 値は操作クライアントに見えるため、機密窓には使用しない。既定では代理にキーフォーカスを許可しない。キーフォーカスのチェックは同時入力を妨げる可能性があるため、比較実験に限る。

### VM での確認範囲

バンドル作成、署名検証、管理画面の表示、通常の TCC プロンプト、保存パネルからの空セッション JSON を確認。管理画面の資格が揃わず、**当該バンドルでの仮想画面作成・代理の配置・非空ログの出力・ワンクリック復元は未検証**。CLI による代理だけの仮想画面配置はチェックポイント 3、CLI の完全遮蔽 AX 回帰はチェックポイント 4 で確認。ネイティブ Skydive、キー／スクロール中継による実際のアプリ効果、実機の物理入力は未検証。

後続の GUI 試行では System Settings から Accessibility と画面収録を許可し、Chrome B を選択して **Create workspace** を押せるところまで進んだ。選択後の 6 試行すべてで代理は開かず、うち状態を採取した 3 試行では「Could not open a verified proxy on the extended display」と表示された。B の矩形は接続前と異なり、状態採取時点では仮想画面はすでに見えなかった。作成コードは元の矩形と一致しなければ代理を開かない。独立した画面列挙では各試行の作成失敗後に主画面だけだったが、アプリの自動ロールバックログは全試行で `displayReleased: false`。アプリが復元前に採取した矩形は接続前の矩形ではないため、`originGeometryRestored: true` を元の位置への復元成功には数えない。試験窓は終了した。

[非空エクスポートのスクリーンショット](evidence/checkpoint-4-export.png) は自動ロールバックの 2 件で、操作ログではない。再ビルド後は System Settings の再設定・再起動を試したが、TCC が `Failed to match existing code requirement for subject dev.parachute.proxy-lab and service kTCCServiceScreenCapture` を出し、再び窓選択前で停止した。GUI E2E は **0 件成功**。代理のスクリーンショット、A への入力と並行した AX・HID クリック・スクロール・Return、ユーザー操作による復元はいずれも未検証。代理の改善より独立操作環境の探索を優先するため、この段階で中断した。
