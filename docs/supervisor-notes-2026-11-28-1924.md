# 監督ノート 2026-11-28（土）19:24 JST

## 19:24 チェック結果（セッション 43186122、19:15:57–19:25:09）

- アプリは健全に稼働中。検出31／表示30、translation_error 0、capture_stall／ocr_error／ストール／自己再起動／クラッシュなし。新規 .ips なし（19:05の2件は既知）。表示遅延 141–502ms。
- 指示チップへの字幕行混入は引き続きなし（instruction_subtitle_excluded 15件）。instruction_displayed 1件は正規の指示「Remember to wash your hands!」→「忘れるなよ、手を洗え！」（19:18:21）。
- 読む表示の display→clear は中央値 3.0秒・最大 7.0秒（前窓 5.0秒／6.0秒、47秒残留は解消）。ただし同一内容の繰り返し表示は継続（6ブロック76文字・7ブロック82文字を 19:17:08–19:17:41 に繰り返し表示、10ブロックも同様）。

## 再起動について（Claude の質問への回答）

- **今は再起動しない。**ユーザーがプレイ中で、現行セッション 43186122 が稼働中のため。再起動はユーザーの区切り（プレイ中断・セッション切れ）で監督が VS Code ターミナルから実施する。
- それまでの間、残作業3（字幕の重複表示対策）に着手してよい。ビルド・テスト・コミットまで進め、再起動は監督の合図を待つこと。
- FEATURES の正しい訳は監督がユーザーに確認する。決まるまで触らないこと。

## 今窓の字幕ゴミ・誤訳（旧ビルドのもの。フィルタ未反映のため、再起動後の検証用に記録）

- id 27「« GOODTIME STATE ou」→「« グッドタイム・ステートか」— GOODTIME STATE 系の断片が表示まで到達。新フィルタの「感嘆符・疑問符なしのほぼ大文字」ルールで落ちるはずの事例。再起動後に同系の表示が消えるか確認すること。
- id 44「TOILESES. / • GOODTIME STATE e」→「トイレ。 / • グッドタイム・ステート e」— 同上。
- id 43「pray」→「祈れ」、id 45「Coral」→「コーラル」— 1語の表示。
- id 22「Don't panic. This is a hold up.」→「慌てるな。手が込んでるんだ。」— hold up の誤訳。なお id 23／24 の同文は「これは足止めだ。」と正しく訳れており、同一原文で訳が割れている。
- id 19「Stranger: Ay!」→「見知らぬ男：アイ！」
- id 38「Locals: In Spanish: What the fuck Is wrong with you?」→「地元の連中：スペイン語で：一体どうなってんだよ？」—「In Spanish:」の直訳が再発。
- 重複表示は継続：id 16／17「Is you crazy?」2回、id 23／24「Don't panic.」2回、id 35／36／37「Stop, asshole! Right now!」3回、id 39／40／41「What the fuck're you doin'?」3回。
- translation_line_discarded 63件（# NOFLUSHERS、SELFIE R3、ZOOM (X1.0)、200M (X10)、ww、NOS など自撮りシーンのUIラベル）。ui_fragment_discarded 42件。

## 確認済み

- 残作業2（SubtitleNoiseFilter、コミット 95dda41、テスト 12/12）はビルド済み・未反映。マップ画面修正（SET DESTINATION のボタン記号トリミング、EXIT→「閉じる」、few-shot 30→33組）も同コミット。いずれも再起動後の目視確認待ち。
- 残作業1は実機で効果確認済み（混入なし）。
