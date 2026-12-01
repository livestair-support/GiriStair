# 03 共通データモデル

## 1. 3 つの層に分ける

```mermaid
flowchart TB
  subgraph storage["保存層（正本）"]
    D["GiriDocument<br/>既存のモデル＋任意キー"]
  end
  subgraph ledger["読み取り層（投影・保存しない）"]
    L["GiriLedger<br/>会・参加・大会・段階・回・組・得点・お題の使用・回答・人"]
  end
  subgraph metrics["指標層（保存しない）"]
    M["GiriMetrics<br/>指標の定義・値・元データの一覧"]
  end
  D --> L --> M
  L --> screens["一覧・詳細・お題/回答"]
  M --> stats["戦績・集計・プレイヤー詳細・共有画像"]
```

| 層 | 役割 | 変更の方針 |
| --- | --- | --- |
| 保存層 | ユーザーが入れた事実だけを持つ（JSON・同期・バックアップの対象） | 既存のモデルを残し、今の形で表せない事実だけを任意キーで足す |
| 読み取り層 | 保存データを、大会・サイト・会の違いをならした共通の形で読む。ID の索引を持つ | 純粋な関数（入力は `GiriDocument`、出力は値）。テストしやすくする |
| 指標層 | 集計の定義（何を・どの単位で・どの日付で・何を分母に数えるか）と、値の元になった記録 | すべての集計画面と共有画像が同じ関数を使う |

### 選択肢とトレードオフ

| 案 | 内容 | 長所 | 短所 | 判断 |
| --- | --- | --- | --- | --- |
| A 全面的な正規化 | 依頼の概念（Entry・Stage・Contest・Prompt・PromptUse・ScoreRecord…）をそれぞれ保存し、今のモデルから移す | 構造がきれい | 3 万行以上の画面とテストの書き換え。保存形式の大移行。古い版・Android との互換を失う。移行の失敗が記録の消失に直結 | 採用しない |
| B 投影＋必要な分だけ追加（推奨） | 保存は今の形を基本とし、共通の形は読み取り層で作る。表せない事実だけ任意キーで足す | 段階的に進められる。各段階で既存データを壊さない。最初の段階は保存形式を変えない | 読み取り層で既存の形の違いを吸収する変換が必要 | **採用** |
| C 現状のまま画面ごとに追加 | 今までどおり | 変更が小さい | 依頼の問題（二重保存・名前の照合・集計の食い違い）が増え続ける | 採用しない |

## 2. 依頼の概念モデルとの対応

依頼の 23 の概念を、保存する実体と読み取り層の型に割り当てます。「新規」は任意キーとして足すもの。

| 概念 | 扱い | 保存する実体 | 読み取り層 | 備考 |
| --- | --- | --- | --- | --- |
| Player | 既存 | `GiriPlayer`＋名前キー | `LedgerPerson` | 登録していない名前も人として扱う（今と同じ） |
| Entry（出場単位） | 読み取り層 | 自分：`TournamentResult`。チーム：`GiriTeam`。全体：`GiriBoardBlock` の出場者 | `LedgerEntry` | 保存の実体は作らない |
| Team | 既存 | `GiriTeam`（大会の中） | `LedgerEntry` | 大会をまたぐ固定チームは今は作らない |
| Event（会） | 既存 | `GiriEvent` | `LedgerMeeting` | 会の中の大会は `parentEventId`（既存） |
| Site | 既存 | `OnlineSite` | `LedgerSite` | — |
| Season | 読み取り層 | `SiteCycleSettings.seasonID`・`seasonNumber`、回の `siteSeasonID` | `LedgerSeason` | 独立の保存は作らない（[10](10_open_questions.md) で再検討） |
| Division（部門・リーグ） | 既存＋新規 | リーグ：`affiliation`・`leagueChanges`。部門：`OnlineSite.division`、**新規** `GiriEvent.siteDivision` | `LedgerSeason` の属性 | 同じ回に複数部門で出る場合に備える |
| Competition | 読み取り層 | 大会＝`GiriEvent`（大会）。サイトのシーズン | `LedgerCompetition` | 競う単位を同じ形で扱う |
| Stage | 既存＋新規 | `ResultStage`（`roundId` が空）・`EventRound.stageId`。**新規** `ruleStageID` | `LedgerStage` | 段階の ID：ネット・スプシ系は `stageId`（回の `EventRound.stageId` と同じ値）、生は段階の記録の `id`（組み合わせもこの ID で結ぶ。今と同じ） |
| Round | 既存 | `EventRound`（ネット）・`StageLap`（生の周） | `LedgerRound` | — |
| Contest（組・対戦） | 既存＋新規 | 全体：`GiriBoardBlock`（**新規** 出場者ごとの点・結果）。自分：`ResultStage.group/opponents`・`StageLap`。組手：`KumiteBout` | `LedgerContest` | — |
| Prompt | 既存 | `ThoughtNote` | `LedgerPrompt` | お題の正本（[05](05_prompts_answers.md)） |
| PromptUse | 新規 | `ThoughtNote.uses` | `LedgerPromptUse` | 旧 `eventId/roundId` は「回答した場所」として暗黙の使用 |
| PromptProvision | 新規 | `ThoughtNote.provisions` | `LedgerPromptProvision` | — |
| Answer | 既存 | `AnswerRecord` | `LedgerAnswer` | — |
| Submission | 既存＋新規 | `AnswerRecord.isSubmitted`、**新規（任意）** `submittedText` | `LedgerAnswer` の属性 | 独立の実体にしない |
| JudgingSession | 将来 | — | — | 実践支援・チーム採点（[07](07_future_extensions.md)）で作る |
| Ballot | 将来 | 今は `AnswerRecord.pointCounts`（点の内訳）だけ | — | 同上 |
| ScoreRecord | 読み取り層 | 回答・段階・周・組み合わせの各値 | `LedgerScore` | 出典（手入力・読み取り・計算）と暫定／確定を持つ |
| RuleTemplate | 既存 | `GiriRule` | — | ひな形 |
| RuleRevision | 新規 | **新規** `GiriEvent.appliedRule`・`OnlineSite.seasonRules`（ルールの写し） | — | `SiteRuleRevision` は日程の版で、別物として残す |
| ProgressionRule | 既存＋新規 | `GiriRuleStage.advanceCount/advanceFraction/advanceNote`、**新規** `advanceClauses` | — | 通過の結果は `ResultStage.outcome`・`GiriBoardBlock` |
| ImportBatch | 将来 | 今の読み取りの下書き（`GiriEventPageDraft` など） | — | [07](07_future_extensions.md) |
| SharePackage | 将来 | — | — | [07](07_future_extensions.md) |

## 3. ER 図（保存層）

「新」は任意キーとして足すもの。人への参照（名前）は線を省略しています。

```mermaid
erDiagram
  GiriDocument ||--o{ GiriEvent : "events"
  GiriDocument ||--o{ ThoughtNote : "notes"
  GiriDocument ||--o{ OnlineSite : "onlineSites"
  GiriDocument ||--o{ GiriRule : "rules"
  GiriDocument ||--o{ GiriPlayer : "players"
  GiriDocument ||--o{ GiriGroup : "groups"
  GiriDocument ||--o{ GiriVenue : "venues"

  GiriEvent ||--o{ EventRound : "rounds"
  GiriEvent ||--o| TournamentResult : "tournamentResult (自分)"
  TournamentResult ||--o{ ResultStage : "stages"
  ResultStage ||--o{ StageLap : "laps"
  GiriEvent ||--o{ GiriStageBoard : "stageBoards (全体)"
  GiriStageBoard ||--o{ GiriBoardBlock : "blocks"
  GiriBoardBlock ||--o{ GiriBoardEntry : "entries (新)"
  GiriEvent ||--o{ GiriTeam : "teams"
  GiriEvent ||--o{ TournamentStanding : "standings"
  GiriEvent ||--o{ KumiteBout : "kumiteBouts"
  GiriEvent ||--o| AppliedRule : "appliedRule (新・写し)"
  GiriEvent }o--o| GiriRule : "ruleID (ひな形)"
  GiriEvent }o--o| OnlineSite : "onlineSiteId"
  GiriEvent }o--o| GiriEvent : "parentEventId"

  OnlineSite ||--o| SiteCycleSettings : "cycleSettings"
  OnlineSite ||--o{ SiteRuleRevision : "ruleHistory (日程の版)"
  OnlineSite ||--o{ SiteLeagueChange : "leagueChanges"
  OnlineSite }o--o{ GiriRule : "seasonRuleIDs (ひな形)"
  OnlineSite ||--o{ AppliedRule : "seasonRules (新・写し)"

  GiriRule ||--o{ GiriRuleStage : "stages"
  GiriRuleStage ||--o{ AdvanceClause : "advanceClauses (新)"

  ThoughtNote }o--o| GiriEvent : "eventId・roundId (回答した場所)"
  ThoughtNote ||--o{ AnswerRecord : "answerRecords"
  ThoughtNote ||--o{ GiriPromptUse : "uses (新)"
  ThoughtNote ||--o{ GiriPromptProvision : "provisions (新)"
  GiriPromptUse }o--o| GiriEvent : "eventID"
  GiriPromptProvision }o--o| GiriEvent : "eventID (任意)"
  AnswerRecord }o--o| GiriPromptUse : "useID (新・任意)"
```

`AppliedRule` は `GiriRule` と同じ形の写しです（別の型は作らず、`GiriRule` をそのまま入れる）。

## 4. 読み取り層の型（投影）

保存しない型です。`GiriDocument` から作り、画面と指標層が使います。ここでは考え方を示し、正確なフィールドは Phase 1 で決めます。

| 型 | 1 件の意味 | 作り方（出典） |
| --- | --- | --- |
| `LedgerMeeting` | 会（親子の会は 1 件にまとめる） | `GiriEvent`（`parentEventId` で親にまとめる） |
| `LedgerParticipation` | 自分とその会との関わり（参加・観覧・主催・運営・リザーバー・見送り・興味あり） | 参加状況・名簿・`derivedSelfRole` |
| `LedgerCompetition` | 競う単位（大会、またはサイトのシーズン） | 大会の `GiriEvent`、サイト＋シーズン ID |
| `LedgerStage` | 段階（安定 ID・種類・順番・適用したルールの段階） | `ResultStage`（段階全体）・`EventRound.stageId`・`appliedRule.stages` |
| `LedgerRound` | 回（回戦・周・ネットの回） | `EventRound`・`StageLap`・`ResultStage`（回） |
| `LedgerContest` | 組・対戦（ブロック・タイマン・組手の 1 戦） | `GiriBoardBlock`・自分の組（`group`・`opponents`）・`KumiteBout` |
| `LedgerEntry` | 出場単位（個人・タッグ・チーム）と、その段階のメンバー | `TournamentResult`・`GiriTeam`・`ResultStage.members` |
| `LedgerScore` | 1 つの値（素点・得票・1 人あたり・順位・勝敗・通過）と、その出典・暫定かどうか | 回答・回・段階・周・組み合わせ |
| `LedgerPrompt` | お題 | `ThoughtNote` |
| `LedgerPromptUse` | お題が出た（出る予定の）場所 | 明示：`uses`。暗黙：回答した会・回（`eventId`・`roundId`） |
| `LedgerAnswer` | 回答（自分の案・提出・他人・チームメンバー・チーム） | `AnswerRecord` |
| `LedgerPerson` | 人（名前キーでまとめる。別名義を含む） | `GiriPlayer`・各名前欄 |

**値の出典と暫定**：`LedgerScore` は `source`（手入力／読み取り／計算）と `isProvisional`（必要な値がそろっていない）を持ちます。手入力と計算が食い違う時は、手入力を表示し、食い違いの印を出します（自動では直さない）。

## 5. 保存するモデルの責務・ID・所有・削除

| モデル | ID | 所有 | ライフサイクル | 削除した時 |
| --- | --- | --- | --- | --- |
| `GiriEvent` | UUID 文字列（不変） | 文書 | 登録 → 参加状況は日時から算出 → 結果 | 最近削除した会へ（30 日）。お題/回答は残し、紐付けを記録（既存） |
| `EventRound` | UUID（名前・並びを変えても不変） | 会 | 日程を追加 → 投稿・投票 → 結果 | お題/回答の紐付けは「削除された回」として残す（既存） |
| `ResultStage` | UUID。段階全体の記録は `stageId` も持つ | 会の自分の記録 | 結果入力で作る | 組み合わせ（`stageBoards`）も一緒に消す |
| `GiriBoardBlock`・`GiriBoardEntry`（新） | UUID | 組み合わせ | 組を作る → 点・結果 → 勝ち上がり | 組と一緒に消える |
| `GiriRule` | UUID | 文書 | 作る → 直す（ひな形） | 適用した写しは残る（新）。今は参照が外れるだけ |
| `appliedRule`・`seasonRules`（新） | 写し元の ID を持つ | 会・サイト | ルールを選んだ時に写す。ルール本体を直しても変わらない（直した時に「反映する」を選んだ場合だけ更新） | 会・サイトと一緒に消える |
| `OnlineSite` | UUID | 文書 | 登録 → シーズン → 休止・再開 | 回の記録（`GiriEvent`）は残す（既存） |
| `ThoughtNote` | UUID | 文書 | お題を作る → 回答・使用・提供 | 使用・提供の記録があれば件数を出して確認する（新） |
| `GiriPromptUse`（新） | UUID | お題 | 予定 → 使用／使わなかった | お題と一緒に消える。会を削除しても使用は残し「削除された会」と表示 |
| `GiriPromptProvision`（新） | UUID | お題 | 提供 → 採用・不採用・未確認 → 使用された | お題と一緒に消える |
| `AnswerRecord` | UUID | お題 | 案 → 提出 → 結果 | お題と一緒に消える（既存） |
| `GiriPlayer` | UUID（参照には使わない） | 文書 | 登録・名前変更・統合 | 記録のない人だけ一覧から削除（既存） |

## 6. 正本と算出

| 情報 | 正本（保存） | 算出（保存しない） | 食い違いの扱い |
| --- | --- | --- | --- |
| 参加状況 | `status`・`isParticipating`・`isInterested`・日時 | 参加予定・参加中・参加済（既存） | — |
| 自分の立場 | 名簿の欄・`selfRole` | 立場（既存 `derivedSelfRole`） | — |
| ネットの回答ごとの結果 | `AnswerRecord`（順位・得点・投票人数） | — | — |
| ネットの回の結果（自分） | 回答がある時は回答。ない時（旧データ・回答を残さない人）は `ResultStage`（回）の値 | 回の結果（回答の値から） | 新規入力では回答⇔回の写しをしない。両方に値がある旧データは回答を優先して表示し、違う時は印 |
| 生の段階の合計（自分） | `StageLap.points`（周がある時）。周がない時は `ResultStage.points` | 段階の合計・組の順位 | 写し（`giriStageSyncedFromLaps`）は残すが、表示は周からの算出を優先 |
| 自分の組・相手 | 手で入れた `group`・`opponents` | 組み合わせに自分がいれば、その組・相手 | 手入力を優先（既存の「手で選んだ値は変えない」と同じ） |
| 段階の通過（自分） | `ResultStage.outcome` | 組み合わせ・得点・通過条件からの候補 | 候補は押した時だけ反映（既存） |
| 最終結果（自分） | `TournamentResult.outcome`・`placement`・`bestOf`・`finalist` | 段階からの候補（既存） | 同上 |
| 大会全体の順位 | `standings`、組み合わせの `GiriBoardEntry.placement`（新） | 全体の得点からの暫定順位 | 公式の順位（手入力）を優先。計算は「暫定」と表示 |
| ルールの内容（過去） | `appliedRule`・`seasonRules`（新） | — | ひな形を直しても変わらない |
| お題の使用状態 | `uses`（新）＋旧 `used` | 未使用・使用予定・使用済み | `uses` が空で `used` が真なら「使用済み（場所・日付不明）」 |
| お題の提供状態 | `provisions`（新） | 未提供・提供済み・採用・不採用・未確認 | — |
| シーズンの合計 | 回答の結果＋そのシーズンに適用したルール | 提出数・平均・規定数への到達 | 保存しない |
| 参加回数・同席回数・率など | — | 指標層（[06](06_analytics.md)） | 保存しない |

## 7. 人の参照

### 方針

- **名前キー（`playerSearchKey`、`Models.swift:1997`）と別名義で人を識別する今の方式を維持**します。登録していない人もそのまま記録できる、という利点を残すためです。
- `GiriPlayer.id` への全面的な置き換えはしません。理由：名前の欄が 30 前後あり、Android 版・旧 JSON との互換を失う。全員を自動登録する必要が出る。単独利用のアプリでは、名前変更・統合を確実に行えれば ID と同等の結果になる。
- 新しく足す欄（出題したい相手・実際に出題した相手・提供先の主催者・共同作題者など）も名前で持ちます。

### 名前欄の一覧を 1 か所にまとめる

- 名前を持つ欄を列挙する関数（仮称 `giriForEachPersonName(in: inout GiriDocument, _ body:)`）を 1 つ作り、名前変更（`renamePlayer`、`Store.swift:704`）・統合（`mergePlayer`、`Store.swift:571`）・人ごとの集計がこれを使うようにします。
- **網羅の検査**：すべての欄に同じ名前「検査用の名前」を入れた文書を作り、名前を変えた後に JSON を書き出して、元の名前が 1 つも残っていないことを確かめます。欄を足して一覧に入れ忘れると検査が失敗します。
- 例外（名前を変えない欄）：参加者ページの読み取り結果（`participantSync` のページの名前）は「その時のページの写し」なので対象外。団体の主催者名はプレイヤーの名前変更では変えない（既存）。

## 8. 既存モデルとの対応表

| 既存 | 新しい概念での役割 | 扱い | 足す項目（任意キー） |
| --- | --- | --- | --- |
| `GiriEvent` | 会。大会の時は Competition、サイトの時はシーズンの 1 回 | 維持 | `appliedRule`、`siteDivision` |
| `EventRound` | ネット・スプシ系の回（Round） | 維持 | — |
| `TournamentResult` | 自分の出場単位の記録（最終結果） | 維持 | — |
| `ResultStage`（`roundId` が空） | 段階（Stage）＋自分の段階の記録 | 維持 | `ruleStageID` |
| `ResultStage`（`roundId` あり） | 回における自分の記録 | 維持（回答がある時は表示上は回答から算出） | — |
| `StageLap`・`StageOtherScore` | 生の周（Round）、自分の組（Contest）の記録 | 維持 | — |
| `GiriStageBoard`・`GiriBoardBlock` | 大会全体の組・対戦（Contest） | 拡張 | `roundID`、`entries: [GiriBoardEntry]` |
| `GiriTeam` | チームの出場単位（Entry） | 維持 | — |
| `TournamentStanding` | 大会全体の公式の順位 | 維持 | — |
| `KumiteBout` | 組手の 1 戦（Contest） | 維持（読み取り層で組として扱う） | — |
| `GiriSideResult` | 会の中のミニ企画（戦績外） | 維持 | — |
| `GiriRule` | ルールのひな形 | 維持 | — |
| `GiriRuleStage` | 段階のルール | 拡張 | `advanceClauses`、得点の計算（プリセット名） |
| `OnlineSite` | サイト | 維持 | `seasonRules` |
| `SiteCycleSettings`・`SiteRuleRevision`・`SiteLeagueChange` | 今の日程・日程の版・リーグ変更 | 維持 | — |
| `ThoughtNote` | お題（Prompt）＋回答の束 | 拡張 | `uses`、`provisions`、`promptTags`、`draftState`、`isStarred`、`coAuthors`、`intent`、`answerDirection`、`derivedFromID` ほか（[05](05_prompts_answers.md)） |
| `AnswerRecord` | 回答・提出・回答ごとの成績 | 拡張 | `useID`、`submittedText`（任意） |
| `GiriPlayer`・`GiriGroup`・`GiriVenue` | 人・団体・会場 | 維持 | — |
| `AppPreferences` | 設定 | 維持 | 保存した検索条件（必要になった時） |
