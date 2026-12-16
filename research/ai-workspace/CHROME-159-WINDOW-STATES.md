# Chrome 159：B の状態だけで内部の Show を無害にできるか

対象は Chrome 159.0.8154.107、macOS 26.6.2、個別 Spaces を変更しない同一セッション・同一 Chrome PID の A / B。操作を代行するのではなく、B に届いた操作が内部で activate を要求しても A のキー・変換・画面を変えないことが目標。Apple Events の `set URL` は既知の活性化トリガーとして使い、純正クライアントが同じイベントを送るとは仮定しない。

## ソース上のゲート

| 層 | 分岐と意味 |
|---|---|
| [`BrowserView::Show / Activate / CanActivate`](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.107/chrome/browser/ui/views/frame/browser_view.cc#1652) | 両方とも閉鎖済みなら終了、初期 WebUI が要求すれば延期。macOS ではブラウザーのアクティブ順序を先に更新する。Show は `Widget::IsVisible()` が真なら `Widget::Activate`、偽なら `Widget::Show`。この判定は `IsVisibleOnScreen` ではない。Activate の非表示チェックは Linux 限定。 |
| [`Widget::Show / Activate`](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.107/ui/views/widget/widget.cc#1107) | Activate はネイティブ Widget と `CanActivate()` が必要。Show はネイティブ Widget が必要で、通常は活性化可否で normal / inactive を選ぶが、非クライアントフレームでは保存済み show state も使う。ブラウザーの `CanActivate` は表示中のアプリモーダル対話がなければ真。偽の場合にも、モーダル側を別途 activate するタスクを予約する。モーダルは安全な抑止策ではない。 |
| [`NativeWidgetMac::Show / Activate`](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.107/ui/views/widget/native_widget_mac.mm#778) | Show は host と delegate が必要。inactive → `kShowInactive`、minimized **という要求** → `kMiniaturizeWindow`、default → delegate の `CanActivate` に従う。normal と明示 Activate（host 必須）は `kShowAndActivateWindow`。既に最小化されていることは「minimized で表示せよ」という要求ではない。Show は visibility 要求の後に `SetInitialFocus` も呼ぶ。 |
| [`NativeWidgetMacNSWindowHost::SetVisibilityState`](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.107/ui/views/cocoa/native_widget_mac_ns_window_host.mm#933) | macOS 14+ の remote application host で活性化要求なら `yieldActivationToApplicationWithBundleIdentifier:`。通常の同一プロセス窓を非活性化表示に切り替えるゲートではない。要求は Mojo bridge へ渡り、登録済みなら `WidgetActivationDelegate::MaybeActivate` にも通知する。 |
| [`NativeWidgetNSWindowBridge::SetVisibilityState`](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.107/components/remote_cocoa/app_shim/native_widget_ns_window_bridge.mm#857) | Hide は `orderOut:`、miniaturize 要求は `miniaturize:` で戻る。表示要求の描画同期は活性化を無効にしない。不可視の親／祖先があれば延期。初回の保留中セッション復元情報があれば活性化要求を inactive に変更する。window-modal sheet は別経路。子窓の親への取り付けが延期されていれば活性化呼出をスキップするが、独立したブラウザー窓には当てはまらない。 |
| Cocoa の活性化分岐 | 通常のトップレベル窓は `activationIndependence` が偽なら先に `[NSApp activateIgnoringOtherApps:YES]`、その後は真偽を問わず `[window_ makeKeyAndOrderFront:nil]`。 [Chrome の NSWindow 実装](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.107/components/remote_cocoa/app_shim/native_widget_mac_nswindow.mm#931) は最小化処理中フラグをクリアして super へ渡す。AppKit 内の最終判定はこのソースにはない。 |
| Cocoa の inactive 分岐 | トップレベルかつ非最小化なら、同じ表示先または main 窓が key でなければ `orderWindow:NSWindowBelow relativeTo:`。別表示先で main が key なら [`orderFrontKeepWindowKeyState`](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.107/components/remote_cocoa/app_shim/native_widget_mac_nswindow.mm#424) が `orderWindow:NSWindowAbove relativeTo:0`。非アクティブ Space では、Space 遷移通知まで一時的に `_preventKeyWindow` をセットする。これは **既に inactive を要求した場合** の処理で、活性化要求には適用されない。 |

- **可視性・遮蔽・Space:** bridge の可視性は AppKit `isVisible` に由来する。host は遮蔽や active Space をコンポジター可視性／画面上の可視性の計算に別途使う。独立窓の `kShowAndActivateWindow` に、遮蔽・画面外・非アクティブ Space を理由に inactive へ切り替える条件は見つからない。単に不可視にしても Show 側の通常表示は活性化を要求する。
- **Key・window level・焦点:** `NativeWidgetMac::IsActive` は key 状態の読み取りで、この経路の早期 return ではない。別経路の `ShouldActivateOnFocusRequest` は機能フラグと、in-process・visible・canBecomeKeyWindow・`NSApp.active` を要求するが、明示 Activate では呼ばれない。AppKit の `canBecomeKeyWindow` は `_preventKeyWindow` と host の `Widget::CanActivate` に依存し、level では分岐しない。bridge の level setter は level／管理属性／カーソル追跡を更新するだけ。別 Space や level が AppKit の結果に影響しないとの証明ではない。

## URL 操作を代行する対照

- インストール済み `scripting.sdef` の `go back` / `go forward` はタブ指定。[`TabAppleScript`](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.107/chrome/browser/ui/cocoa/applescript/tab_applescript.mm#258) は `CanGoBack/Forward` を確認して `NavigationController::GoBack/Forward` → `GoToIndex`。URL 指定の `WebContents::OpenURL` delegate を通らない。 `reload` も controller へ直接渡すが、同じエントリーの再読込（POST 再送確認あり）で、今回は実行しない。いずれも新しい任意 URL の追加にはならない。
- Omnibox の候補を受理する通常経路は `OpenSelection` → `OpenMatch` → [`ChromeOmniboxClient::OnAutocompleteAccept`](https://chromium.googlesource.com/chromium/src/+/refs/tags/159.0.8154.107/chrome/browser/ui/omnibox/chrome_omnibox_client.cc#948) → `chrome::OpenCurrentURL` → `Navigate`。既存の通常窓・現在のタブなら Apple Events の delegate による明示 `kShowWindow` はない。ただし候補受理経路の存在は、バックグラウンドの `AXValue` だけで AXPress 可能な候補が生じる証拠ではない。

## 実測

同じ使い捨てプロファイルの A で日本語の `か` が未確定であることをページイベントで確認し、ウィンドウ ID で B を指定した。B は試行の操作前に WindowServer のキー外観要求が 0。履歴は実験の準備に限り CDP で用意し、評価対象の操作は Apple Events のみ。カウントは WindowServer の active-key appearance **要求**で、セレクターの実行スタックは採取していない。

| 操作 | 結果 |
|---|---|
| 仮想側 B を AX で最小化 → Apple Events `set URL` | **2/2** で `AXMinimized=true` を読み戻した後、URL が変わり、B がキー外観を各 1 回要求。A は両方で blur して Return 前に確定。サンプル中で B が物理側と矩形交差した回数は **29/102、29/101**。画素露出時間は未測定。 |
| Apple Events `go back` | **2/2** で対象タブだけ C → B、キー外観要求なし、A の blur なし、Return で `か` を確定。物理矩形交差 **0/67、0/67**。 |
| Apple Events `go forward` | **2/2** で対象タブだけ B → C、キー外観要求なし、A の blur なし、Return で `か` を確定。物理矩形交差 **0/80、0/58**。 |
| 空タブ → Omnibox `AXValue` → 候補の `AXPress` | 候補の押下は **0 回**。再試行 1 は URL を読み戻せたが、B の AX ツリーに一致する候補なし。再試行 2 は B の AX 窓を取得できず設定前に終了。いずれも A は Return で確定。初期プローブは入力欄自身を候補として誤検出し、押下後に各 1 回キー外観要求と A の早期確定、URL 変化なし（2/2）。候補押下の結果には数えない。 |

最小化の 2 回目では、最小化前の ScreenCaptureKit 画像 2 枚は異なるハッシュだったが、最小化中は取得できた 2 枚が同一。最小化中のライブ描画は立証できず、1 回目はキャプチャ補助プロセスの AppKit 初期化不備のため撮れなかった。**最小化に耐性はなく、遮蔽や非アクティブ Space は今回は実測していない。** ソースに外部から設定できる安全なゲートが見つからなかったことは、OS が原理的に他の手段を許さないという結論ではない。

生ログ: `~/.devin-files/parachute-virtual-windows/stock-activation-loop.log`、`stock-activation-suggestions.log` と、ログが指す各試行ディレクトリ。
