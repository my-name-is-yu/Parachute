# Chrome の新規ウィンドウが A を前面から外す経路

macOS 26.6.2 の隔離 VM、Chrome 154.0.8037.93、使い捨てプロファイル、SIP/TCC を変更せず合成データで測定。A は主画面の AppKit fixture、B の初期窓は仮想画面。SLPS の前面 PID、NSWorkspace のアクティブ化、A のネイティブ key 離脱と 48 字の合成 HID 入力を別々に観測した。純正 Skydive / Computer Use や物理入力は試していない。

## Chrome は何を呼ぶか

- `dtrace` は権限不足、使い捨て B だけに行った LLDB attach は `Not allowed to attach to process`（debugserver の `task_for_pid` が `0x00000005`）。ランタイムのスタックは取れていない。Chrome Framework の `strings` に `activateIgnoringOtherApps:`・`activateWithOptions:`・`makeKeyAndOrderFront:`、`nm -m` には今回の検索に合う呼出元なし。セレクターの存在だけでは実行を示さない。
- インストール版と同じタグの [browser command controller](https://github.com/chromium/chromium/blob/154.0.8037.93/chrome/browser/ui/browser_command_controller.cc#L735) は `IDC_NEW_WINDOW` を `NewWindow` に渡す。[通常プロファイルの生成処理](https://github.com/chromium/chromium/blob/154.0.8037.93/chrome/browser/ui/browser_commands.cc#L968) は新規の通常窓を作り `GetWindow()->Show()` を呼ぶ。[BrowserView](https://github.com/chromium/chromium/blob/154.0.8037.93/chrome/browser/ui/views/frame/browser_view.cc#L1624) は新規窓の Widget を show し、[Widget::Show](https://github.com/chromium/chromium/blob/154.0.8037.93/ui/views/widget/widget.cc#L1119) はアクティブ化可能なら `kNormal` を指定。[NativeWidgetMac::Show](https://github.com/chromium/chromium/blob/154.0.8037.93/ui/views/widget/native_widget_mac.mm#L758) は通常窓を `kShowAndActivateWindow` にし、[macOS ブリッジ](https://github.com/chromium/chromium/blob/154.0.8037.93/components/remote_cocoa/app_shim/native_widget_ns_window_bridge.mm#L1040) はセッション復元・activation-independent な窓などの分岐を除き、`[NSApp activateIgnoringOtherApps:YES]` を `makeKeyAndOrderFront:` **より前に**実行する。
- [AppController の直接呼出](https://github.com/chromium/chromium/blob/154.0.8037.93/chrome/browser/app_controller_mac.mm#L2133) は Dock の `commandFromDock:` 用であり、今回 Dock は操作していない。通常の Cmd+N で最も整合するのは上記の窓表示側の経路。対照の plain `makeKeyAndOrderFront:` は前面化しなかった（[既報](FRONTING.md)）。また、Cmd+N を送らない IPC と Apple Event でも再現したため、キー配送やその合成フォーカスだけが前面化の原因ではない。**Chrome 実行時にどのセレクターを通ったかは未確認**。

## 実測結果

| 仮説・経路 | 3 回の結果 |
|---|---|
| (a) B がすでに active だと思えば強制 activate は何もしない | fixture へ合成フォーカスを送って Cmd+N。強制呼出の前に `NSApp.isActive == YES`、その直前まで SLPS は A。それでも強制 activate 後に B 前面化・A key 離脱 **3/3**、A は各 6 字。Chrome 内部の `NSApp.isActive` は直接読めないが、同じ合成レコードを送った Chrome Cmd+N でも既報どおり前面化する。 |
| (b) `--silent-launch` / `--no-startup-window` | [Chromium の起動条件](https://github.com/chromium/chromium/blob/154.0.8037.93/chrome/browser/ui/startup/startup_browser_creator.cc#L338) をもとに、各フラグ付きのプロセスを先に開始し、同じプロファイルへの IPC で初期窓を開いてから仮想画面へ置いた。以後の Cmd+N は各 **3/3** で B 前面化・A key 離脱。起動時の窓抑制であって、その後のアクティブ化を抑止する設定ではなかった。 |
| (b) `--new-window` IPC / AppleScript 相当 | 同じ使い捨てプロファイルへの `--new-window`、または B の PID 宛ての Apple Event `make new window`。キー・合成フォーカスなしで、各 **3/3** 新窓が仮想画面に出て B が前面化し、A が key 離脱。[AppleScript 側の窓生成](https://github.com/chromium/chromium/blob/154.0.8037.93/chrome/browser/ui/cocoa/applescript/window_applescript.mm#L100) も `Show()` を呼ぶ。いずれも Chrome 固有の経路。 |
| (c) 外部から LaunchServices 上の B の種類を変更 | [既存の呼出例](https://gist.github.com/0xced/2044955) に従い `_LSSetApplicationInformationItem` で B の ASN の `_kLSApplicationTypeKey` に `UIElement` または `BackgroundOnly` を要求。戻り値は各 **3/3** で 0 だったが、直後の独立した読み戻しは全回 `Foreground → Foreground`。各 **3/3** で新窓・前面化・A key 離脱。外部変更が成立した証拠はなく、実際に agent 化された Chrome の挙動までは判定できない。 |
| (d) `SLSRegisterConnectionNotifyProc` で事前通知 | 観測クライアントの接続に 729/730（旧資料では自身の非アクティブ化／アクティブ化）、808（順序変更）、1202（yabai では Cmd+Tab 時刻）を登録。**12/12** 呼出が 0、コールバックは **0 件**。SLPS と NSWorkspace は B の前面化を **3/3** 観測し、A は SLPS 観測の **4.55–9.01 ms 後** に key 離脱。事前通知も、通知を起点とした復元も実証できなかった。 |

前面化した全 **24/24** 試行で復元は送らず、A は 48 字中 **5–7 字**で停止した。これは never-steal でも、前面を奪った後に戻す brief-steal でもない。以前の [高速復元](FOLLOWUP.md) は B の前面遷移を観測してから戻すため引き続き brief-steal。

`SLSSetConnectionProperty` は接続のキー値 API だが、A の持続的な優先度や B の activate 拒否に使えるキーは確認できず、推測したキーの書込みは行っていない。既報の A 先行 SLPS 指定は B の前面化を防がない。公開 `TransformProcessType` に対象 PID/ASN を指定する経路はなく、B には注入していない。PID 宛て CGEvent tap は入力イベントの経路で、B 自身の WindowServer RPC を拒否するフックではない。通知の登録成功から、別接続への事前通知や veto が可能とも不可能とも結論しない。[旧通知の資料](https://github.com/rentzsch/ForceQuitUnresponsiveApps/blob/master/CGSInternal/CGSNotifications.h) · [yabai の通知用途](https://github.com/koekeishiya/yabai/blob/b96339d/src/mission_control.c)。

## 再現

```sh
cd research/ai-workspace
bash run.sh fronting .work/chrome-wall fixture-ignore-routed chrome-notify chrome-ipc \
  chrome-make chrome-silent chrome-no-startup chrome-agent chrome-background --isolated-synthetic-vm
```

Apple Event は Chrome を名前や bundle ID で起動せず、試験窓の PID を指定して `make new window` と同じ `core/crel`（クラス `cwin`）を送る。現在の TCC 権限をプロンプトなしで照会し、許可されなければ送らない。LaunchServices の試行は試験窓と所有 PID を照合し、その一時インスタンスの ASN だけを対象にする。

[24 試行のログと attach 失敗](evidence/chrome-activation.tar.gz)。
