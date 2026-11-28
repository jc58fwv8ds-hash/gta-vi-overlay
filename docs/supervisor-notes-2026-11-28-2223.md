# 監督指示（2026-11-28（土）22:23、草の者）— 誤訳バッチ第2弾と POOL_SEQ／Gambit bay の確認

監督チェック22:09回の誤訳への監督判定（誤訳の採否は監督判断で適用する本人委任による）。

## 辞書（reading-terms）への追加を承認
- FOCUS → フォーカス
- THROW → 投げる
- LOOK ACCELERATION → 視点移動の加速
- INVERTED CONTROLS → 反転操作
- HORIZONTAL LOOK SENSITIVITY → 横方向視点感度
- CONTROL SCHEME → 操作方法
- DONNIE'S TRAILER → ドニーのトレーラー（トレーラーは移動住宅）
- SHOELESS KEYS → シューレス・キーズ（地名はカタカナ）
- MARKED BILLS → マーク付き紙幣
- VERY LOW → 非常に低（設定値として）

## コード側で対処すること
- 「I Settings」→「秘密の隠し場所！」: アイコン付き「Settings」の誤読で、C2系の文字化けとして対処すること。
- 「12 scored P」「$1,153 sag SO」のようなOCRゴミの訳出: 辞書に入れず、ノイズフィルタ側で対処すること。

## 辞書に入れないもの
- 「Vetman bay」→「ベテラン・ベイ」: 「Wetman Bay」のOCR誤読が原因で、辞書では直らない。OCR側の問題として記録だけする。

## 確認するもの（POOL_SEQ と Gambit bay）
- POOL_SEQ 再現テストで1件失敗、最悪2075ms（ocr_worker_hedged 後に write_failed で再起動）。killLocked の修正中と承知している。原因と修正、再測定の結果を節目で報告すること。
- 22:10:56、字幕チャネルで「Gambit bay」→「ギャンビット・ベイ」を検出・表示。地図カード見出しの字幕混入の疑い（C7関連）。C7がこのケースをカバーしているか確認し、していなければ対処すること。
