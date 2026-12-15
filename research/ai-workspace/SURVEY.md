# 独立 AI ワークスペース：先行調査

「macOSの一般的な挙動を、変更不可能な制約だと最初から仮定しないでください。」画面の分離、入力配送、アプリ内 responder、GUI セッションは別々に実証する。瞬間的な奪取と後からの復元は無干渉に数えない。

| 実装 | 何を分離するか | 次に反証すべき点 |
|---|---|---|
| [SpaceO](https://github.com/ParthJadhav/SpaceO/tree/163798f) | 同じログインの仮想画面に実アプリ、別の操作経路で入力。現在の `PRIVATE_API_SUPPORT.md` は focus-without-raise を未提供と明記し、管理された Chromium には別のブリッジがある | 別画面は別 seat ではない。同プロジェクトの `FINDINGS.md` のフォーカス getter は ABI 不一致でクラッシュしたとの記録があり、再利用しない。自動復元を無干渉と混同しない |
| [trycua/cua](https://github.com/trycua/cua/tree/c41cbc0) | AX と対象 PID へのイベントを併用。背景ピクセルクリックには合成フォーカス、ローカル座標、primer を使用 | 公開課題 [#9642](https://github.com/trycua/cua/issues/9642) は合成フォーカスのクラッシュ、[#9387](https://github.com/trycua/cua/issues/9387) は Electron の背景スクロール、[#9254](https://github.com/trycua/cua/issues/9254) はシートの取得と SwiftUI 要素を報告。各報告は未再現 |
| [winctl](https://github.com/NSExceptional/winctl/tree/295a027) | 外部プロセスから SCK・AX・対象 PID/ウィンドウのマウス／キーを使用。背景のゲーム操作を README で報告 | README の環境は SIP 無効・AMFI 緩和。それらを変更せずに別 PID 上で対照と突き合わせる。日本語 IME・新規シートの分離は未確認 |
| [Agent Screen](https://github.com/Fanzzzd/agent-screen/tree/9d5c78a) | 仮想画面＋ネイティブ操作。背景操作とは別に、フォーカスの貸し出し・入力保留を使うルートもある | 貸し出しは今回の「そもそも奪わない」と区別する。同一アプリを複数セッションで使う場合、README は交互操作としている |
| [yabai](https://github.com/koekeishiya/yabai/tree/b96339d) | ウィンドウ・Spaces の配置。追加の Spaces 操作の一部は scripting addition に依存 | 入力分離の証拠ではない。SIP を変更する経路は試さない |
| [yomado](https://github.com/chekusu/yomado/tree/c999c76) | 同一ログインの名前付き仮想画面を純正の計算機操作ツールに見せる | README 自身がフォーカスと入力の共有を明記。純正が画面を選べることと無干渉は別 |
| [codex-computer-use-lab](https://github.com/hqhq1025/codex-computer-use-lab/tree/15effbd) | 純正実装の外部解析。要素操作、PID 宛ての座標・キー、表示カーソルを別レイヤーとして扱う | 純正 Skydive が同一の経路を使う、あるいは外部から任意の画面・セッションに固定できる証拠ではない |

ホストでは `hw.model=VirtualMac2,1`、`kern.hv_support=0`、`VZVirtualMachine.isSupported=false`。この VM 内で Virtualization.framework によるネストを起動できる環境ではない。実機上のゲスト、別 GUI セッション／WindowServer、純正ツールをその内側で実行する構成の可否までは判断していない。
