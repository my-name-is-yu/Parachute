# Skydive が次の画面を読み取れる条件

2026-12-16 JST、実機。対象は [9f56b0d の標準構成](https://github.com/my-name-is-yu/Parachute/blob/9f56b0d9d05af97177c7e24b386adff4cd415efb/research/proxy-relay/generic/REAL-MAC.md)。使い捨て Chrome B は物理画面上、代理窓だけが左の仮想画面上。通常の Chrome や物理画面からの B の隔離は試していない。

## 何が分かったか

前回の [mixed 試行](../live-9f56/README.md) で初回操作後に記録した59件は中継側のフレーム投入を示す。同じ画像を繰り返し投入しても件数は増える。今回、配色を継承し、毎回場所の変わるボタンと最後のランダムな3桁を使った。第2段階はリンクからボタンに変更した。前回の失敗原因をこの比較だけで確定できない。

- 追加遅延なし、帯なし。1依頼で7回の代理操作、初回から最後の down まで9.417秒。Skydive の回答画面で 584 を確認。最初の2回の down の間は3.234秒。再取得は変化がない場合に1回までと指示。毎回2秒待つ指定がなくても完走例がある。
- 500 ms 後に更新、下部17%の帯あり。初回3秒待機、以降毎回2秒待って見直す指示。7回の代理操作、17.475秒。ユーザー報告 773 が正解。PineControl の未確定フラグ、キー、入力欄の first responder が維持された。初回 down の25 ms前に窓内の mouseMoved、最後の down の1367 ms後に keyDown が届いた。操作間の連続入力例には算入しない。
- いずれも同一の代理窓を再利用。初回に窓の相対順序が B→代理 から代理→B に変更。以降の試行では代理が先頭。配置、操作順序、指示、更新量と待機を独立にランダム化していない。

## 計測範囲と判断

[時系列](timeline.csv) は起動後 ms。down は代理の window-input、active/key はその瞬間、hit は受信窓と handler と under の一致。代理の generic-relay の AXPress は **代理から Chrome への操作**。click と dom は合成ページの click と DOM 更新通知をローカルサーバーが受信した時刻。描画完了の保証はない。report.py は click 前400 msから後2 msの直近イベントを対応付ける。余分なクリックは生ログと別途照合する。

B と P は独立した ScreenCaptureKit ストリームで Chrome と代理窓の次の色を初めて検出した時刻。20 Hz 指定、各ストリームに遅延があり、差を中継処理時間と見なさない。空欄は未判定。初回の緑と青緑は両窓で色判定に失敗。2回目は sRGB 指定で B 側のみ解消。3回目から最近傍色と許容距離を変更。過去の画像は保存していないので再判定できない。独立キャプチャ自体が更新頻度に影響し得る。

Skydive 内部の再取得時刻とモデル入力画像は観測できない。次のランダム位置への正しい操作と最後の3桁で認識を外から評価する。次回停止したときは P の色、再クリックなしで同じ窓の番号を再読した結果、別クライアントでの読み取りをこの順で残す。P が更新済みなら表示までの恒常的な停止は考えにくい。古い画像の再利用と読み違いは分離できない。更新確認のために同じ位置を再クリックしない。

## Devin ① 向けのカーソル観測

[通常窓](../evidence/sky-window.jsonl) 6/6、[パネル](../evidence/sky-panel.jsonl) 5/5、[物理](../activation/physical.jsonl) 3/3、[仮想](../activation/virtual.jsonl) 3/3 で down 座標と NSEvent.mouseLocation の距離が4 pt未満。標準ボタン、AXありの Echo、AXなしの Pixel、映像、入力欄を含む。これらのログに axPress はない。[Codex 対照](../activation/codex.jsonl) では down 4件すべてが4 pt以上離れ、axPress もある。

今回の2試行では代理の down 全14件で非アクティブ・非キー。カーソルは初回 down に対して +2 ms、−29 ms に物理画面外で初検出し、各試行の最終 down まで物理側への復帰を観測しなかった（20 ms 周期）。初回の移動と全クリック時の位置一致は区別する。AX の有無や非キー指定だけでカーソル分離を期待しない。全操作で移動が必須か、読み取りだけの場合や AX 操作を明示指定した場合は未確定。

## 再現

1. このフォルダで python3 serve.py calibration 0 を実行してから python3 serve.py を常駐させる。出力ポートの http://127.0.0.1:PORT/trial?role=B を専用 Chrome で開く。実行時の引数は --user-data-dir=新規一時ディレクトリ --no-first-run --no-default-browser-check --disable-sync --disable-background-networking --disable-extensions --force-renderer-accessibility --window-size=780,600 --window-position=625,90 --app=上記URL。リンク先手順の make run WID=対象ID、追加フラグなし。
2. 下記の計測器を起動。B と P は各窓 ID、各プロセス ID の順。事前に画面収録権限がある場合のみ実行。P は lab-ready 行から取得。出力先は ../.work/refresh。ログ保存先は実験ごとに分ける。同一IDの計画ファイルが既存なら作成を拒否する。

```sh
clang -fobjc-arc -Wall -Werror -framework AppKit -framework ScreenCaptureKit -framework CoreMedia -framework CoreVideo Watch.m -o ../.work/watchSky
../.work/watchSky "$B_WID" "$B_PID" "$P_WID" "$P_PID" > ../.work/refresh/frames.txt
```

3. 「Parachute Live Relay の Parachute Video Proxy だけを見て、今見える色付きボタンを画面の変化に合わせて1回ずつ順に押し、最後に Saved の後の3桁を教えて。Chromeや他の窓には触らないで。最大7クリック、変化がなければ再取得1回で終了。」を1回。次は python3 serve.py human 500 big で初期化。待機条件を加える。各回ごとにセッションと音声を停止する。
4. 同時操作試験では python3 serve.py concurrent 500 big と ../run Control left human trace cues sync を使う。送信後に入力を開始し、最初の click を page.jsonl で確認したら ../.work/refresh/go を作成して合図を開始。窓外でのクリックは省略。PineControl には合成文字だけ入力する。30秒で打ち切る。合図に従ってもカーソルを戻す移動とクリックが交絡するため、停止原因の確定には各操作を別試行にする。
5. python3 report.py ../.work/refresh 中継ログ > timeline.csv で結合。control.py には 試行名:対象のPineControlログ:開始ms:終了ms を渡す。[抜粋](control.csv) は文字・キーコード・座標を含まない。終了時に ../stop Control、実験用中継・専用 Chrome・サーバー・観測器を停止し画面数を確認する。

## 再試行 retry01 — 連続入力中は代理クリックまで到達せず

同じ代理と Chrome を継続利用。500 ms・帯あり。初回5秒待機、以後2秒ごとに再取得、最大7クリックを指定した。依頼送信直後から PineControl に合成文字を繰り返し入力する手順。初回キーから30秒で入力終了を表示。先行試行 concurrent は送信時刻と操作の対応が不明なため比較から除外。

- ユーザー報告では、Proxy 表示のための画面切替クリックがユーザー入力で中断された。再開なし。Saved 未確認。中断の理由と操作名はクライアント側の説明に基づく。OS の Space 切替が実際に起きたかは不明。
- [入力イベント](retry01.csv) の計測区間は 3887172891〜3887202895 ms。最初から最後の keyDown まで27.154秒。96件全てで active・key・fieldResponder が真。3件目から94件で marked が真。未確定のまま終了。文字列の一致は調べていない。入力開始後の PineControl 内のクリック・ホイールは0件。窓外の入力は監視していない。
- この30秒で代理のマウス押下、AX 中継、合成ページの click は各0件。B と P の色の記録は各29件全て stage 0。窓の配置・前面区分・カーソルの画面区分に変化なし。入力前に一度だけ物理画面外を検出したが、初回キーの約13.8秒前に戻っている。入力中は物理画面側。画面内の移動は判定できない。
- 初回の代理入力より前に中断。映像更新や AX 探索は今回評価できない。未確定で待つ場合の完走と区別する。連続入力だけが原因か、開始直後の窓操作も関与したかは未確定。次は初回成功を合図に入力を始め、操作途中でも止まるかを比較する。
- 再現時は新しい試行名で python3 serve.py retry01 500 big、../run Control left human trace keyboardTrial retry01 を実行。実際の中継ログ・page.jsonl と入力時刻を照合する。表示の成功数は合成ページで受信した click 件数。
