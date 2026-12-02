# 04 大会の進行・ルール・得点計算・通常サイト

## 1. 階層の定義

```
会（GiriEvent）
└ 大会（会の中に複数あってよい：parentEventId）
   └ 段階（予選・敗者復活・本戦・準決勝・決勝…）
      └ 回（回戦・周・ネットの回）
         └ 組（ブロック・タイマンの対戦・組手の 1 戦）
            └ お題の出題（同じお題が複数の組・回で出てよい）
               └ 回答 → 得点
```

- **段階の並びではなく「進出の経路」で表す**：段階どうしは「通過」「敗者復活へ」「シード」「主催の発表」でつながります。予選 → 本戦 → 決勝の配列は、経路の 1 つの形にすぎません。
- **3 種類の段階を区別する**：
  - ルールで予定している段階：適用したルールの写し（`appliedRule.stages`）。
  - 実際にあった段階：記録した段階（`ResultStage` の段階全体・`EventRound.stageId`）・組み合わせ。
  - 自分が出た段階：自分の記録（結果・組・お題/回答）がある段階。
- 横並びは「複数の出場単位の組」、タイマンは「2 つの出場単位の組」、ネットのブロックも「複数の出場単位の組」として同じ形で扱います（読み取り層の `LedgerContest`）。

## 2. 変えないこと

今の仕様のうち、この設計でも守る約束です（AGENTS.md）。

- ルールの流れを先にまとめて作らない。決勝まで進むとは限らず、何回戦から準々決勝になるか分からない大会があるため（0.33）。
- 通過した後の次の段階は、ユーザーが保存するまで作らない（0.5）。候補は出す。
- 敗退した後の、結果のない段階は出さず記録もしない（0.33）。ただし大会全体の記録（組み合わせ・上位成績）は自分の敗退後も残せる。
- 自動で入れた候補は、手で選び直した値を上書きしない。
- 決勝の結果は自動で決めない（0.32）。

## 3. 段階を ID で結ぶ

- 段階の ID は今の形を正本にします：ネット・スプシ系は `stageId`（回の `EventRound.stageId` と段階の記録の `stageId` が同じ値、`ResultEditors.swift:1338`）、生大喜利は段階の記録（`ResultStage`）の `id`（組み合わせ `GiriStageBoard` もこの ID で結ぶ）。読み取り層はどちらも同じ「段階 ID」として扱います。
- **新規** `ResultStage.ruleStageID`：その段階が、適用したルールのどの段階か。今は名前の照合（`giriRuleStage(for:in:)`、`SiteCycleLogic.swift:1406`）で探しているのを、ID で引けるようにします。
- 名前の照合（`giriSameStageName`）は、`ruleStageID` がない旧データの候補づくりと、読み取り（記事・スクショ）の照合にだけ使います。候補は保存する前にユーザーが確認します。
- これにより「2回戦」と「予選2回戦」の重複の発生源を減らします。既存の「同じ回をまとめる」（0.34）は旧データのために残します。

## 4. 大会全体の記録（組み合わせの拡張）

今の `GiriBoardBlock`（`Models.swift:1560`：組の名前・メンバー・勝ち上がり）に、任意の項目を足します。

```
GiriBoardBlock（既存）
  id, name, members: [String], winners: [String]
  roundID: String?            // 新：どの回（周）の組か。空は段階全体
  entries: [GiriBoardEntry]   // 新：出場単位ごとの点・結果（任意）

GiriBoardEntry（新）
  id
  name: String                // 人の名前、またはチーム名
  members: [String]           // チームの時だけ
  points: [Double?]           // お題ごとの点（分からないお題は nil）
  total: Double?              // 合計を手で入れた時だけ。空なら points から算出
  placement: Int?             // 組の中の順位（公式に分かる時だけ）
  result: String              // advanced / eliminated / repechage / bye / absent / ""（未入力）
  advanceReason: String       // block（組の上位）/ overall（全体の上位）/ seed / organizer / ""
  memo: String
```

- `entries` がない組は今までどおり（メンバーと勝ち上がりだけ）。`entries` がある時、`winners` は `result` から算出し、両方に値がある時は `entries` を優先します。
- 自分の組がこの中にあれば、自分の記録（`ResultStage` の組・相手・点）は**ここから算出**して表示できます。手で入れた自分の記録がある時はそちらを表示し、違う時は印を出します。
- 他のブロックの点がそろっている時だけ、全体の順位・通過候補を計算します。欠けている時は「暫定」と表示し、確定の順位は作りません。
- 新しい項目の `result` などは、既存の列挙型（`TournamentOutcome`）に値を足さず、**新しい構造の文字列**として持ちます。既存の列挙型に値を足すと、古い版が文書全体を読めなくなるためです（[08](08_migration_risks.md) §1）。

## 5. 記録の 3 段階を同じ構造で扱う

| 段階 | 何を入れるか | 保存する場所 | 例 |
| --- | --- | --- | --- |
| 1 簡易 | 大会名・日付・最終結果だけ | `GiriEvent`＋`TournamentResult.outcome` など | 「ベスト 8」だけ |
| 2 自分 | 自分の段階・回・組・相手・点・回答 | `ResultStage`・`StageLap`・お題/回答 | 予選 A ブロック 2 位で通過 |
| 3 全体 | 組み合わせ・全員の点・通過の経路・上位成績 | `stageBoards`（`entries` を含む）・`standings` | 全ブロックの点と決勝トーナメント |

- 2 は 3 の一部（自分の組だけ）として表せます。1 から 2・3 へは、後からいつでも足せます。
- 同じ大会の簡易記録と詳細記録は同じ `GiriEvent` の中にあるので、二重には数えません。

## 6. ルールの構造

ルールを形式ごとの専用モデルにせず、独立した設定の組み合わせにします。**既存の `GiriRule` の項目はそのまま使い**、足りない所だけ足します。

### 6-1. 参加・対戦

| 設定 | 既存の項目 | 足すもの |
| --- | --- | --- |
| 個人・タッグ・チーム、人数 | `tournamentFormat`・`teamSize`・`impromptuTeams` | — |
| チーム名の有無、メンバー変更 | `noTeamNames`・`hasMemberChanges`・`GiriRuleStage.memberChange` | — |
| 横並び・タイマン・総当たり・組手 | `knockout`・`GiriRuleStage.lineup`・`battleKind` | 総当たりを形式の選択肢に（文字の値なので古い版でも読める） |
| 1 組の人数、周回数、お題数、回答数 | `lineup`・`roundCount`・`promptCount`・`answersPerPrompt` | — |

### 6-2. 審査

今の `judging`（文字）を、次の 3 つに分けて持てるようにします（新しい任意の項目。空なら今の `judging` の文字を `giriJudgingCategory` で分類して使う）。

- 方式：印象（挙手・拍手を含む）・加点・超加点・ネット投票・勝敗のみ・その他
- 単位：お題ごと・複数お題をまとめて（今の `votesPerPrompt`）
- 配点のメモ：「3 票振り分け」など

### 6-3. 得点の計算

**評価値**と**集計方法**と**集計の対象**を分け、順番に並べた手順として表します。

```
GiriScoring（新・任意）
  steps: [GiriScoreStep]
  display: perVoter / percent / points / rank   // 表示する値
  fractionDigits: Int                            // 表示の丸め（保存値は丸めない）

GiriScoreStep
  into: prompt / round / stage / season / team   // 何の単位にまとめるか
  value: points / perVoter / voteRate / placement / placementPoints / wins / manual
  select: all / top(n) / dropLowest(n)
  combine: sum / mean / weightedMean / max / min
  bonus: Double?                                  // 加算（投票ボーナスなど）
```

**順番が違えば別のルール**です。

| ルール | 手順 |
| --- | --- |
| お題ごとに最高点の回答を採用して合計 | ① 回答→お題：最高（max） ② お題→段階：合計 |
| 全お題の全回答から上位 3 回答の合計 | ① 回答→段階：上位 3・合計 |
| 複数お題の平均得票率 | ① 回答→段階：得票率・平均（算術か加重かを選ぶ） |
| チーム全体の上位回答だけで競う | ① チームの回答→段階：上位 n・合計 |
| タッグの 2 人の値の合計 | ① 回答→シーズン（各メンバー）：規定数の上位の平均 ② メンバー→チーム：合計 |

**今の設定は、この手順のプリセット**として読みます（保存は今の項目のまま。新しい組み合わせを選んだ時だけ `GiriScoring` を書く）。

| 今の設定 | 場所 | 手順としての意味 |
| --- | --- | --- |
| `StageScoring.total` | `FeatureLogic.swift:265` | 回答→段階：1 人あたり・合計 |
| `StageScoring.bestPerPrompt` | 同上 | 回答→お題：1 人あたり・最高 → お題→段階：合計 |
| `GiriRuleScoring.allAnswers` | `SiteCycleLogic.swift:704` | 回答→シーズン：得票率・算術平均 |
| `GiriRuleScoring.topRequired`・`GiriRuleLeague.topAnswerCount` | 同上・`:751` | 回答→シーズン：得票率・上位 n・算術平均 |
| `GiriRuleScoring.total` | 同上 | 回答→シーズン：得点・合計 |
| `GiriRuleScoring.perRound` | 同上 | まとめない（回ごとに通過を決める） |
| `GiriRuleStage.rankBy`（total・average） | `:975` | 回→段階：合計／平均 |
| `GiriRuleTagDivision.teamScoring`（sum・average）・`memberShortfallZero` | `:918` | メンバー→チーム：合計／平均、足りない人は 0 |

**得票率の定義**：サイトによって分母が違うため、値の元（得点・投票人数・1 人の満点）を保存し、率は表示の時に計算します（今の `ResultStage.voteRate`・`pointsPerVoter`、`Models.swift:1888`）。ルールに「どの値を表示するか・分母・丸め」を持たせ、**定義が違うサイトの率を集計で混ぜません**（[06](06_analytics.md)）。投稿数や投票人数が違う回を平均する時に、算術平均か投票人数での加重平均かもルールで選びます（今は算術平均）。

**チーム・個人・回答の得点を区別する**：回答ごとの得点（`AnswerRecord`）、個人の得点（原案者ごと、既存の `drafter`）、チームの得点（チームの回答・メンバーの合計）を別に計算します。

**未入力と 0**：`nil` は未入力、0 は 0 点。必要な値が欠けている計算結果は「暫定」とし、順位を確定しません。

### 6-4. 通過

```
GiriAdvanceClause（新・任意。GiriRuleStage.advanceClauses）
  scope: block / overall / match          // 組の中・段階全体・タイマン
  pick: top / topFraction / atLeast / winner / manual
  count: Int?                             // 上位 n
  fraction: String?                       // "1/2" など
  rounding: ceil / floor / round          // 割合の端数（今は切り上げ：11 人の上位半数は 6 人）
  threshold: Double?                      // 指定得点以上
  excludeAlreadyAdvanced: Bool            // ほかの条件で通過した人を除いて数える
  destination: next / repechage / stageID // どこへ進むか
  tieBreak: String                        // 同点の時（メモ）
```

- 複数の条件は「または」でつなぎ、上から順に当てはめます。例：各ブロック上位 1 名 ＋ それ以外の全体の得点上位 2 名 → `[block・top 1]`・`[overall・top 2・除く]`。
- 今の `advanceCount`・`advanceFraction`・`advanceNote` は 1 つの条件として読みます。範囲が分からない（組の中か全体か）旧データは推測せず、今と同じ判定（`giriAutoOutcome`、`SiteCycleLogic.swift:1881`）を使います。
- **自動で判定できない条件**（主催の発表など）は `manual` とし、通過・敗退は手で入れます。条件の文章は `advanceNote` に残します。

## 7. ルールの階層と版

```
ひな形（GiriRule、ルール一覧で編集）
  └ 適用した版（appliedRule／seasonRules：選んだ時の写し）
       └ 段階（ResultStage：ルールから写した値。大会ごとに直せる）
            └ 回・組（例外はその記録のメモ・値）
```

- **適用した版を持つ（新）**：大会は `GiriEvent.appliedRule`、通常サイトはシーズンごとの `OnlineSite.seasonRules`（シーズンのキー → ルールの写し）。ひな形を直しても、過去の大会・終わったシーズンの表示と計算は変わりません。
- ひな形を直して保存する時、そのルールを使っている大会・シーズンがあれば「使っている大会・シーズンにも反映しますか？」と聞きます（反映する／これから使う分だけ／キャンセル）。反映しない時は、使っていた所に直す前の内容を写して残します。
- **実装済み（Phase 2 の最初）**：
  - 大会の詳細・登録・結果入力の「このルールを直す」から直した時は、**その大会は直した内容になります**（段階・日程は作り直さず、写しだけ）。反映するかを聞くのは、ほかに使っている大会・シーズンがある時だけです。
  - 新しいシーズンを始める時は、ルール一覧の今の内容（ひな形）を使います。前のシーズンの写しは前のシーズンにだけ使います。
  - ルールを消しても、使っていた大会・シーズンには消す前の内容を写して残します（ルールの選択は外れる）。
  - 写しのない以前の記録は、ルール一覧の今の内容で表示します。その記録を保存した時に、その内容を 1 回だけ写します。起動時の一括の移行はしません。
- 段階より下は今のコピー方式（`giriFillingStage`、`SiteCycleLogic.swift:1483`）を維持します。汎用の 4 階層の継承の仕組みは作りません。理由：今の「選んだ時に写す・その後は大会ごとに直す」で足りており、継承を足すと「どこで決まった値か」が分かりにくくなるため。
- 「未設定・継承・明示的に無効」の 3 状態は、新しく足す項目だけ（`nil` = ルールのまま、値 = この段階だけ変更、`none` = 使わない）。
- テンプレート（0.24〜0.28）は今までどおり「よくあるルールのプリセット」で、別の構造にはしません。
- ルールを決めなくても大会は登録できます（今と同じ）。

## 8. 通常サイト・シーズン・リーグとの共通化

| 部分 | 大会と共通にする | サイト独自のまま |
| --- | --- | --- |
| 日程の生成 | — | `SiteCycleLogic.swift`（周期・不定期・次のお題待ち・休み・特別日程） |
| 回の記録 | 1 回 ＝ `GiriEvent`（今と同じ）。お題/回答・回答ごとの結果は大会の回と同じ | 回の番号・シーズン・所属の写し（`siteCycleNumber`・`siteSeason*`・`affiliation`） |
| 得点・平均 | 得点の計算（§6-3）を同じ関数で行う。シーズンに適用したルールの版で計算する | — |
| 順位・昇降格 | — | `leagueMovement`（確定）と `siteQualification`（出場資格）を分ける（今と同じ） |

### 8-1. 監視用の回と参加記録を分ける

- **今**：起動時に、決めていない回も `join: false` の `GiriEvent` として作ります（`Store.swift:1014`）。日程を直すたびに重複の削除とつなぎ直しが必要です（`Store.swift:1031`、`SiteCycleLogic.swift:286`）。
- **これから**：一覧のカード・サイト詳細の日程・通知は、日程の計算結果（`siteSeasonCycles`、`SiteCycleLogic.swift:2198`）と既存の記録から作ります。`GiriEvent` は「参加する」「見送る」「お題を入れる」「結果を記録」の時に初めて作ります。
- **既存の記録**：中身のない `join: false` の記録は消さずに残します（整理するかは後で確認）。
- **調べてから変える点**：未定の回の通知（新しいお題・投稿締切の前）、カレンダー、一覧のカード、お題/回答の「今の回」が `join: false` の記録に頼っていないか。Phase 3 の最初に呼び出し元を洗い出します。
- **洗い出した結果（Phase 3 の最初）**：未定の回の通知（`planNativeReminders`）、一覧のサイトのカード、お題/回答の「今の回」は `join: false` の記録を使っています。カレンダー（参加した回だけ）、サイト詳細の履歴（参加・見送りだけ）、再開する回の番号（参加・見送り・結果のある回だけ）、集計は使っていません。
- **決めたこと（実装）**：画面と通知を作り直さず、**記録の保存の仕方だけ**を変えます。起動時・サイトの保存時には今までどおり `join: false` の `GiriEvent` を作りますが、それは**メモリの中だけ**に置き（監視用の回）、ファイル・バックアップ・同期には書きません。参加・見送り・興味あり・キャンセル・結果・日程の手直し・お題/回答を付ける・会の画面で保存する、のどれかをした時に初めて保存します（`GiriStore.storedDocument`、`giriIsMonitoringCycle`）。開き直すと、保存していない回は日程から作り直します。
  - 理由：一覧・通知・お題/回答が記録の ID でそのまま動き、変更が保存の 1 か所で済むため。日程を直した時のつなぎ直し（`createSiteCycle`）も、メモリの中の回にそのまま効きます。
  - 監視用の回の ID は起動のたびに変わります。通知を押して会を開く処理はないので影響はありません。
  - 以前の版で保存した中身のない回はそのまま残します（整理は後で確認）。
  - **Q18 の決定（2026-12-02）**：以前の版が保存した、何もしていない**終わった**回は、開いた時に消します（`removeEmptyPastSiteCycles`。お題/回答・メモ・参加・見送り・結果のある回、日付の分からない回、休止中のサイトの回は残す）。過去の回は「参加した回を追加」の「日程から選ぶ」で、まだ記録していない終わった回（シーズンのあるサイトは今のシーズン）から押すだけで追加できます（`sitePastCycleChoices`）。

### 8-2. その他

- **複数部門**：同じサイトの同じ回にシングルとタッグの両方で出る場合に備え、回の記録に部門（新 `GiriEvent.siteDivision`）を持たせ、回の識別（`cycleKey`）に部門を含めます。実際にそういう参加があるかを確認してから実装します（[10](10_open_questions.md) Q11）。
- **過去を上書きしない**：過去の所属・日程・結果は回の記録の写しを正本とし、サイトの今の設定を変えても書き換えません（今と同じ）。
- **リーグへの進出資格と確定**：資格（`siteQualification`）だけでは所属を動かさず、確定（`leagueMovement`）と適用日（`nextLeagueEffectiveDate`）で動かします（今と同じ）。

## 9. 大会の入力フロー

### 登録

- 大会名と日付だけで保存できます（今と同じ）。ルール・段階・参加者・組み合わせは任意です。
- 前回の同じシリーズ・同じ主催の大会のルールを候補に出します（今の `giriStageTemplateSource`、`FeatureLogic.swift:758` を、適用した版から取るように変える）。

### 結果

1. 結果入力を開くと、上に「分かっていること」に応じた入口を出します：**最終結果だけ**／**自分の結果**／**組み合わせ・全体**。どれから入れても同じ大会の記録になります。
2. 読み取り（記事・スクショ・ブロック表・トーナメント表）は今までどおり、確認してから空欄にだけ入れます。
3. **同じ値を 2 回入れさせない**：
   - ネットの回の結果：回答の結果を入れれば、回の結果は表示上そこから出す（回の欄へ写さない）。
   - 生の段階の合計・組の順位：周の点から出す。
   - 自分の組・相手：組み合わせに自分がいれば、そこから出す。
4. 通過・敗退・最終結果の候補を出し、押した時だけ反映します（今と同じ）。
5. 次の段階：勝ち上がった人から組み合わせの候補を作ります（今の「次の段階の組み合わせに入れる」）。自動で組んだ組み合わせには「自動で組んだ」の印を付け、結果を入れるか確認を押した時に外します（新 `GiriStageBoard.origin`）。

### 公式の順位と計算した順位

- 手で入れた公式の順位（`standings`・`GiriBoardEntry.placement`・自分の `placement`）を優先して表示します。
- 計算した順位は「暫定」として並べて出し、食い違う時は印を出します。自動では直しません。

## 10. 大会形式ごとの保存例

保存する値（正本）、算出する値、手で確かめる点を示します。名前・数値は説明用の例です。

### 例 1 予選 3 周の合計点で通過（生・横並び 5 人・各周お題 2 題・加点審査）

```yaml
event: { meetingType: tournament, appliedRule: { stages: [予選(lineup: 横並び5人, promptCount: 2, advanceClauses: [overall・top 4]), 決勝] } }
tournamentResult.stages:
  - 予選 { stageId: S1, ruleStageID: R1,
          laps: [ {group: A, opponents: [4人], points: [3, 5]},
                  {group: C, opponents: [4人], points: [4, 2]},
                  {group: B, opponents: [4人], points: [6, 1]} ] }
stageBoards（任意）: S1 → 周ごとの組、entries に全員の点
```
- **算出**：自分の予選合計 21。全員の点がそろっていれば全体の順位と通過候補（上位 4）。
- **手で確かめる**：他の人の点が一部しかない時は順位は「暫定」。通過は手で入れる。

### 例 2 横並び予選からタイマンのトーナメントへ

```yaml
appliedRule.stages: [予選(横並び4人, advanceClauses: [block・top 1]), 本戦(タイマン), 決勝(タイマン)]
stageBoards: 予選 → A〜H ブロック（winners 各 1 名）
             本戦 → 1 対 1 の組を 4 つ（origin: generated → 確認後に外す）
tournamentResult.stages: 予選 advanced / 本戦 advanced / 決勝 runnerUp
```
- **算出**：本戦の相手（自分の組から）。最終結果の候補「準優勝」。

### 例 3 敗者復活あり

```yaml
stages: 予選（自分：eliminated）→ 敗者復活（自分：advanced）→ 決勝
stageBoards.予選.entries: { name: 自分, result: repechage }
stageBoards.敗者復活.entries: { name: 自分, result: advanced, advanceReason: block }
```
- 予選の自分の記録は「敗退」のまま（今の仕様：敗者復活へ回れば敗退）。経路は全体の記録の `repechage` で表す。

### 例 4 シードありの大型タイマントーナメント

```yaml
participants: トーナメント表の順（knockout: true、今と同じ）
stageBoards.1回戦.entries: { name: シードの人, result: bye }
自分の記録: 2回戦から（1回戦の記録は作らない）
```
- **算出**：各回戦で当たりうる相手（今の `giriBracketOpponents`）。

### 例 5 各ブロックの上位者と、全体の得点上位者が通過

```yaml
advanceClauses: [ {scope: block, pick: top, count: 1},
                  {scope: overall, pick: top, count: 2, excludeAlreadyAdvanced: true} ]
```
- **算出**：全ブロックの点がそろっている時だけ候補。欠けていれば暫定。

### 例 6 自分の最終結果しか分からない

```yaml
tournamentResult: { outcome: placed, bestOf: 8 }   # stages は空
```
- 集計では大会参加 1・ベスト 8 として数え、予選通過率などの分母には入れない（段階の記録がないため）。

### 例 7 ネット：上位半数が通過・回戦数が決まっていない

```yaml
appliedRule.stages: [予選(advanceClauses: [overall・topFraction 1/2・ceil])]
rounds: 予選1回戦（日程）→ 通過したら「予選2回戦」を候補から足す（保存まで作らない）
自分の回の結果: 回答の結果から算出、出場人数は結果画面の投稿数（今と同じ）
```

### 例 8 ネット：タイマンで複数回答の合計点

```yaml
contest: 2 人の組（stageBoards、または自分の組の opponents に 1 人）
scoring: [回答→組：得点・合計]、advanceClauses: [match・winner]
```

### 例 9 ネット：各お題の最高得点回答を採用

```yaml
ResultStage.scoring: bestPerPrompt（既存）  # = [回答→お題: max] → [お題→段階: 合計]
```

### 例 10 チーム戦・途中でメンバーが変わる

```yaml
event: { tournamentFormat: team, hasMemberChanges: true }
tournamentResult.stages[予選]: { members: [A, B, 自分] }
tournamentResult.stages[決勝]: { members: [A, C, 自分], absentMembers: [B] }
回答: isTeamAnswer: true, drafter: 原案の人（空はチームの回答）
```
- **算出**：個人の成績は原案の人に、チームの成績はチームに（今の 0.28 の仕様）。

### 例 11 総当たり・組手

- 組手：今の `kumiteMains`・`kumiteBouts`（主役から見た勝敗）。読み取り層では 1 戦ずつ組として扱う。
- 総当たり：組み合わせの 1 組に全員を入れ、`entries` に勝ち・負け・引き分けの数（新しく足す数値。必要になった時）を持つ。各対戦まで残したい時は組手と同じ形の記録を段階に持たせる（将来）。

### 例 12 自分が敗退した後も大会全体を残す

```yaml
tournamentResult.stages: 予選（eliminated）   # 自分の記録はここまで
stageBoards: 本戦・決勝の組み合わせと勝ち上がり（自分は入っていない）
standings: [優勝 X, 準優勝 Y]
```
- 本戦・決勝は「自分が出た段階」ではないので、到達段階・通過率には入れません。大会の詳細では全体の表として表示します。

## 11. 実装の状況（Phase 2 の残り）

| 設計 | 実装 | 決めたこと |
| --- | --- | --- |
| §3 段階を ID で結ぶ | `ResultStage.ruleStageID`、`giriRuleStage(for: ResultStage, in:)`、`giriLinkingRuleStages` | 結果入力を開いた時に名前で結べた段階は ID を付ける（保存した時に書く）。ルールを選び直した時は名前で結び直す |
| §4 組み合わせの拡張 | `GiriBoardBlock.entries`（`GiriBoardEntry`）・`roundID`、`GiriStageBoard.origin` | `winners` は消さず、結果を入れた人は結果に合わせて書く（以前の版でも勝ち上がりが見える）。順位は公式を先に、点が欠けていれば暫定 |
| §6-4 通過 | `GiriRuleStage.advanceClauses`（`GiriAdvanceClause`）、`giriAdvanceCandidates` | 組が 2 つ以上ある以前の上位○人は推測しない。境目の同点・点の欠け・主催の発表があれば、決められる人だけ候補にして残りを敗退にしない。`tieBreak` は今はメモだけ（画面はまだ） |
| §9 結果の入口 | 結果入力の「分かっていることから入れる」 | まだ何も入れていない大会だけに出す |
| §9 同じ値を 2 回入れさせない | 組み合わせの自分の組から、周・段階の点・ほかの人の点・順位を空欄にだけ入れる。違う時は印 | 組・相手は以前どおりいつも合わせる |

| §6-2 審査の分け方 | 方式は今の `judging`（選択肢に「ネット投票」「勝敗のみ」を足した）、単位は `votesPerPrompt`（ルールの段階にも足した）、配点のメモは `judgingNote`（段階・ルールの段階） | 方式を別の項目にはしない（今の `judging` の文字がそのまま方式で、選択肢から選ぶ）。新しい 2 つの方式は、選択肢の文字の時だけ集計で分ける |
| §6-3 得点の計算 | `GiriScoring`（`Scoring.swift`）：回答の値 → お題ごと → 数えるもの → まとめ方 → 加算。`ResultStage.scoringSteps`・`GiriRuleStage.scoringSteps`、ネットの段階の集計（`giriStageScoreSummary`） | 手順は「お題ごと → 段階」の 2 段に限る（依頼の表の 1〜3 行目を満たす）。今の競い方 2 つはプリセットとして読み、保存は今の `scoring` のまま。平均の手順は通過ラインまでの残りを出さない |

| §6-3 シーズン | `GiriRule.scoringSteps`：通常サイトのシーズンの成績を手順でも出す（`giriSeasonTotals(scoring:)` → `ruleScore`。回ごとにまとめる） | 今の平均（得票率・1人あたりの点）と規定回答数はそのまま出し、手順の値は「ルールの計算」として並べる |
| §6-4 周の合計・進む先 | `giriLapTotalBoard`（周ごとの組の点を人ごとに合計・平均して段階全体を 1 つの組にする）、`GiriAdvanceClause.destinationStageID` | 周ごとの組がある段階は、ルールの段階の「順位の決め方」（合計・平均）で決める。以前の上位○人・割合は段階全体の条件にする。進む先の段階は説明に名前を付ける（候補の結果は「通過」） |
| §9 読み取り | 組み合わせ表の画像の「名前＋点」の行（`giriBoardScoredLine`。点の単位か「＝」の式がある時だけ）を組の点に入れる | 名前の中の数字と間違えないよう、単位のない数は点にしない |

チーム・タッグの手順は、今のタッグ部門の決まり（`GiriRuleTagDivision.teamScoring`：合計・平均、足りない人は 0）で足りるため、新しくは作りません。
