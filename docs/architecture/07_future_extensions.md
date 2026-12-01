# 07 将来の機能（チーム内の共同採点・実践支援・取り込み）

ここに書く機能は Phase 6 以降です。今は「後から足せる構造になっているか」を確かめるための設計にとどめ、保存形式は実装する時に確定します。

## 1. チーム内の共同採点・端末間の共有

### 1-1. 前提

- 専用のサーバーは使いません。常に同期できるとは考えず、**代表者が集めて配る方式**を基本にします。近距離通信（端末どうしの直接通信）は将来の選択肢です。
- iCloud 同期（同じ Apple Account の端末どうし）と、違う Apple Account のチームメンバーとの共有は別の仕組みです。混ぜません。

### 1-2. 流れ

```mermaid
sequenceDiagram
  participant R as 代表者
  participant M as メンバー
  R->>M: お題を共有（共有ファイル：お題の写し）
  M->>R: 自分の回答案（共有ファイル）
  R->>R: 回答セットを作る（版 v1）
  R->>M: 回答セット v1
  M->>R: 採点（回答セット v1 への投票）
  R->>R: 合算・順位・採用を選ぶ
  R->>M: 採用結果
  Note over R,M: 採用した回答を、各自が自分の提出候補に入れる（自動では入れない）
```

### 1-3. 共有するデータ

```
GiriTeamPackage（共有ファイル。拡張子は .giristair-team を想定）
  format: "giristair-team", version: 1
  sessionID                   // 共同採点の 1 回
  kind: prompt / answers / answerSet / ballots / decision
  prompt: { promptID, text, imageData? }        // お題の写し（個人のお題帳の記録そのものではない）
  members: [ { memberID, displayName } ]
  answers: [ { answerID, memberID, text, updatedAt, deleted } ]
  answerSet: { version, answerIDs, order }      // 投票の対象を固定する
  rule: { version, points: [4,3,2], limits, selfVote, anonymous, shuffle, adoptCount, perMemberLimit, tieBreak, revealTiming }
  ballots: [ { ballotID, voterMemberID, answerSetVersion, ruleVersion, scores: { answerID: points }, submittedAt } ]
  decision: { answerSetVersion, adoptedAnswerIDs }
```

- **同じものを何度読み込んでも増えない**：すべて ID で上書きします。同じ投票者・同じ回答セットの版の投票は、新しい方で置き換えます。
- **回答セットを変えた後の投票**：投票は回答セットの版を持ちます。違う版への投票は合算に入れず「古い版への投票」として分けて表示し、出し直しを頼みます。
- **回答の変更・削除**：回答セットを確定した後の変更は新しい版にします。削除は `deleted` の印で伝えます。
- **匿名の表示**：回答者を隠して表示しても、自己投票の禁止や原案者は内部の `memberID` で判定します。**表示上の匿名と、データの匿名は別**です。共有ファイルを調べれば、原案者や個々の投票が分かることを画面で明示します。

### 1-4. 守ること

- **共有する前に確認画面**を出し、含めるお題・回答・相手を見せます。未提出の回答・未公開のお題（[05](05_prompts_answers.md) §9-5）・チームの外に出すべきでない回答を誤って含めないためです。
- **取り込んでも個人の記録を勝手に変えない**：取り込んだ内容は「共同採点」の領域に保存し、個人のお題帳・回答・成績には、ユーザーが採用を選んだ時だけ入れます。チーム内の採点は公式の戦績に入れません。
- **大きさの上限**：QR コード 1 つに入れるのは招待や短い回答程度にし、回答の多いセット・画像は共有ファイルで渡します（AirDrop・メッセージ・OS の共有）。ファイルの大きさの上限、形式と版の検査、壊れたファイルの拒否を行います。
- **プロジェクト設定の変更が必要**：独自のファイル形式を開けるようにするには、Info.plist 相当の設定（文書の種類の宣言）を足す必要があります。実装の前に、理由と影響を説明して確認します。

## 2. 生大喜利の実践支援

### 2-1. 現場での集計

```
GiriLiveScoringSession（将来）
  id, eventID?, stageID?, roundID?, block    // 大会に結ばなくても使える
  status: notStarted / judging / provisional / final
  method: show of hands / applause / impression / points / super points / win-loss
  entries: [ { entryID, name } ]
  log: [ { at, entryID, promptUseID?, delta, kind: add / subtract / undo } ]   // 操作の記録
```

- 値は操作の記録から計算します（加算・減算・直前の取り消し・途中保存ができる）。
- **確定**した時だけ、大会全体の記録（組み合わせの `GiriBoardEntry`、[04](04_competition_rules.md) §4）に書き出します。確定前は「暫定」と表示します。
- 大会の登録がなくても集計の道具として使えます。
- 公式の結果・個人で付けた点・チーム内の採点を区別し、戦績に入れるのは公式の結果として確定したものだけにします。
- チーム内の採点（§1）・ネットの投票結果・現場の集計で、点の計算は同じ関数（[04](04_competition_rules.md) §6-3）を使います。用途と公開の範囲は分けます。

### 2-2. お題の進行

- 出題リスト（[05](05_prompts_answers.md) §6）に沿ってお題を表示・切り替えます。予備・延長戦用のお題に切り替えられます。
- 表示しただけでは使用にしません。「出題した」を押した時に `GiriPromptUse` を `used` にします。
- タイマー・組手の勝敗・総当たりの表は、同じ集計の画面の中に置き、新しいタブは作りません。

## 3. サイト連携・取り込み

### 3-1. 今の読み取りを共通の形にする

今は読み取りごとに別の下書きがあります（`GiriEventPageDraft`・`GiriNetResultPage`・`GiriLiveResultReading`、`FeatureLogic.swift`）。これらを共通の「取り込み案」に変換してから確認画面に出すようにします。

```
GiriImportDraft（将来）
  source: { method: manual / paste / ocr / file / page / api / share, url?, fetchedAt }
  items: [ { target: 会 / 段階 / 組 / 結果 / 回答 …, value, match: new / fill / conflict } ]
```

- **新規・補完・競合を分ける**：空欄を埋めるものはそのまま、すでに値がある欄と違う値は「競合」として並べ、確認なしに上書きしません（今の「入力済みの欄は変えない」と同じ）。
- 取り込んだ元（URL・日時・方法）は、必要な記録にだけ残します（今は参加者ページの同期 `participantSync` だけ）。

### 3-2. 守ること

- 他人の回答本文を大量に自動で集める機能は作りません。今の結果スクショの読み取りの「ほかの人の回答も入れる」は、ユーザーが選んだ時だけ・自分が見ている画面の範囲だけ、のままにします。
- サイトごとに利用規約・robots.txt・API の有無を確認し、許されている範囲でだけ取得します。ログインや制限を回避しません。連続アクセスや定期取得はせず、ユーザーが開いた時に読みます（今の参加者ページの確認と同じく、同じ会は 1 分に 1 回まで）。
- iOS で常にバックグラウンドで見張ることはできない前提です。更新は「開いた時」「ユーザーが押した時」に限ります。
- サイトごとの解析は本体のデータ構造から切り離し、失敗しても手入力の機能と既存データに影響しないようにします。
- 特定のサイト名・サイト固有の仕組みを製品コードに書かない、という既存の方針（AGENTS.md 0.9）を守ります。サイトごとの連携を作る場合は、ユーザーが選んで有効にする任意の設定にします。
