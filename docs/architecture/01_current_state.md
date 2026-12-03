# 01 今の構造・できていること・構造上の問題

調査対象は GiriStair main `068114e`。パスは `native/GiriStair/` からの相対です。

## 1. 全体像

### 1-1. 構成

| 部分 | 場所 | 状態 |
| --- | --- | --- |
| iPhone・iPad 版 | `native/GiriStair/`（SwiftUI、約 3.5 万行） | 0.4 から Swift。App Store の Bundle ID `com.livestair.giristair` |
| 回帰テスト | `native/Tests/DomainRegression.swift` | 実際のモデル・ストア・日程計算を macOS でコンパイルして約 780 項目を検査（CI `native-ios.yml`） |
| UI テスト | `native/UITests/TabNavigationTests.swift` | タブ・形式の切り替え（CI `native-ui.yml`） |
| Android 版 | `lib/`（Flutter） | デバッグ APK のみ（Google Play 未公開）。同じ JSON 形式（schema 1）を読む |

### 1-2. 保存とデータの流れ

```mermaid
flowchart LR
  V["各画面"] -->|"store.run・saveXxx"| S["GiriStore.mutate<br/>Store.swift:59"]
  S -->|"検査 validate"| D["GiriDocument<br/>Models.swift:1536"]
  D -->|"原子的に書き込み"| F[("Documents/giristair.json<br/>schemaVersion 1")]
  F -->|"初回だけ"| O[("giristair.flutter-v1.json<br/>旧 Flutter 原本")]
  F -->|"1日1回"| B[("自動バックアップ")]
  D -->|"文書全体のスナップショット"| C[("CloudKit 非公開DB<br/>レコード account-manifest-v2")]
  C -->|"新しい方で上書き"| D
```

- **1 つの JSON 文書**にすべてを保存します（`GiriDocument`：events・notes・players・onlineSites・venues・preferences・groups・deletedEvents・rules）。
- 読み込み時に厳しく検査し（`validate()`）、`schemaVersion == 1` 以外は読みません（`Models.swift:1987`）。読み込みに失敗している間は保存しません。
- 新しい項目は任意のキーとして足し、値がある時だけ書きます（0.19 以降の方針）。
- **iCloud 同期は文書全体を 1 つのレコードとして送受信**します（`AccountSync.swift` `synchronize`、レコード名 `account-snapshot-v1`）。項目ごとの統合はなく、更新日時が新しい方で上書きします。
  - 追記（2026-12-03）：同期は LiveStair の新しい仕組みの写しになりました。文書はレコード `account-manifest-v2` の内容として送ります（GiriStair は別に送るファイルがないので、文書全体を 1 つ送る点は同じ）。上書きの決め方も同じです。

### 1-3. 画面の構成

| タブ | 主な画面 | 主なファイル |
| --- | --- | --- |
| 登録 | 会の登録（4 形式・会の種類・参加者・チーム・ルール・読み取り） | `EventEditor.swift`・`ParticipantImport.swift`・`EventPageWeb.swift` |
| 一覧 | 一覧／月間カレンダー、会の詳細、サイトのカード、サイト詳細 | `EventList.swift`・`Calendar.swift`・`EventDetail.swift`・`SiteCycleViews.swift`・`Directories.swift` |
| 戦績 | まとめ・大会一覧、結果入力（ルール・読み取り・段階・回・組み合わせ） | `Results.swift`・`ResultEditors.swift`・`Boards.swift` |
| お題/回答 | 回答モード（形式タブ）・お題モード（電球ボタン）・お題の画面・回答の投稿 | `Thinking.swift` |
| 設定 | 集計・共有画像・プレイヤー・団体・会場・サイト・ルール一覧・通知・データ管理・同期 | `Settings.swift`・`Sharing.swift`・`ProfileDetails.swift`・`Groups.swift`・`Rules.swift`・`DataManagement.swift` |

画面遷移は `Navigation.swift` の `GiriNavigation`（一覧の詳細・戦績の結果入力・お題/回答の行き先）でタブをまたいで行います。

### 1-4. 主なモデルと責務

| モデル | 場所 | 責務（今） | 主な参照 |
| --- | --- | --- | --- |
| `GiriEvent` | `Models.swift:462` | 会・大会・ネット大会・**通常サイトの 1 回**・組手・ライブ・会の中の結果・参加者ページの同期まで、84 個のキーを持つ | `onlineSiteId`・`parentEventId`・`ruleID`・`venueId` |
| `EventRound` | `Models.swift:134` | ネット・スプシ系の「回」（投稿・投票の日程、ブロック、並列のお題数）。`stageId` で段階にまとまる | `GiriEvent.rounds` |
| `TournamentResult` | `Models.swift:402` | **自分の**最終結果・チーム名・メンバー・段階の記録 | `GiriEvent.tournamentResult` |
| `ResultStage` | `Models.swift:213` | 段階の記録。`roundId` が空なら段階全体、あれば回の記録。組・相手・得点・通過・審査方法・ボーダー・メンバー | `roundId`・`stageId` |
| `StageLap`・`StageOtherScore` | `Models.swift:262`・`275` | 生大喜利の「周」ごとの組・相手・お題ごとの点・同じ組の他人の点 | `ResultStage.laps` |
| `GiriStageBoard`・`GiriBoardBlock` | `Models.swift:1554`・`1560` | 大会全体の組み合わせ（段階ごとのブロック・対戦のメンバーと勝ち上がり） | `id` = `ResultStage.id` |
| `GiriTeam`・`TournamentStanding` | `Models.swift:1390`・`1428` | 大会のチーム、大会全体の上位成績 | 名前の文字列 |
| `KumiteBout`・`GiriSideResult` | `Models.swift:2024`・`1588` | 組手の 1 戦、会の中のミニ企画の結果（戦績外） | 名前の文字列 |
| `GiriRule`・`GiriRuleStage` ほか | `SiteCycleLogic.swift:1062`・`975` | 保存して使い回すルール（通常サイトのシーズン・大会）。リーグ・タッグ部門・特別日程・段階の流れ | 大会は `ruleID`、サイトは `seasonRuleIDs` |
| `OnlineSite`・`SiteCycleSettings`・`SiteRuleRevision` | `Models.swift:1273`・`SiteCycleLogic.swift:47`・`172` | 通常サイト、今の日程の決まり、過去の日程の版、リーグ変更の履歴 | 回は `GiriEvent`（`cycleKey`） |
| `ThoughtNote` | `Models.swift:864` | お題（本文・画像・作題者・種類・URL）＋回答の束＋会・回への紐付け＋使用済みフラグ。`kind` は回答（answers）・お題（prompts）・自由（free） | `eventId`・`roundId`・`resultStageId` |
| `AnswerRecord` | `FeatureLogic.swift:132` | 1 つの回答：自分／他人（`answerer`）・提出（`isSubmitted`）・印・結果（順位・得点・投票人数・内訳）・チーム回答・原案者 | `ThoughtNote.answerRecords` |
| `GiriPlayer`・`GiriGroup`・`GiriVenue` | `Models.swift:990`・`1646`・`1471` | プレイヤー（別名義・X）、主催団体、会場（部屋・地図） | 会からは**名前**で参照 |

## 2. 今できていること（作り直さない）

依頼にある機能のうち、すでに実現しているものです。設計はこれらを維持する前提です。

**予定・参加**
- 4 形式（生／長考／短考／スプシ系）と会の種類（通常・大会・企画・組手・ライブ）。参加予定・参加中・参加済の自動表示、興味あり・キャンセル・観覧。
- 名簿からの立場の判定（参加者・主催・共催・MC・審査員・リザーバー・観覧。`FeatureLogic.swift:965` `derivedSelfRole`）。
- 会場（施設と部屋・地図・都道府県）、開場・開始・終了、参加費、エントリー期間、道具、ハッシュタグ、シリーズ。
- 参加者の文字貼り付け・画像読み取り・URL 読み取り、参加者ページの増減確認（0.36）。
- 1 日の会の中の複数の大会（`parentEventId`。集計では会として 1 回）。会の中のミニ企画（`sideResults`、戦績外）。
- 一覧（検索・形式タブ・条件・折りたたみ）、月間カレンダー、カレンダー書き出し、通知（当日・開始前・締切前・エントリー）。

**通常サイト**（`SiteCycleLogic.swift`）
- 次のお題の 4 パターン、投稿と投票の重なり、不定期、次のお題待ち、運営の都合の休み、しばらく休む、見送り。
- シーズン（番号・ID・名前を分ける）、日程の版（`ruleHistory`）、リーグと昇降格の適用日、プレーオフなどの特別日程、タッグ部門と回ごとの相手、過去の回の追加。
- シーズンの合計（提出数・平均得票率・規定回答数／上位 N 回答の平均。`SeasonAnalytics.swift`）。

**大会**
- 段階（種類・形式・審査方法・お題数・通過枠・ボーダー）、ネットの回（ブロック・並列のお題）、生の周、組み合わせ（ブロック・トーナメント表、画像から）、最終結果（優勝〜ベスト 16・決勝進出）、上位成績。
- 個人・タッグ・チーム・即席、途中のメンバー変更、組手。
- ルールの適用（流れの最初の段階だけ作る）、次の段階の候補、勝ち上がりの確認、結果記事・結果スクショの読み取り、同じ回のまとめ。

**ルール**（`SiteCycleLogic.swift`・`Rules.swift`）
- 保存ルール（通常・大会）、テンプレート、画像からの読み取り、リーグごとの決まり、タッグ部門、特別日程の計画、エントリー。

**お題/回答**（`Thinking.swift`）
- お題の登録（通常・画像・穴埋め）、作題者・改題の印、URL、画像の読み取り、まとめて登録、ピン留め。
- 自分の回答（印・採用・並び）、他人の回答（ツボ）、チームの回答（原案者・メンバーの回答）、回答ごとの結果、X の投稿画面を開く共有。
- 作ったお題（使用済み／未使用の切り替え）、自由メモ。

**プレイヤー・集計・データ**
- 別名義、X アカウント、統合、団体、フリガナの一括設定、対戦の記録、好きな回答。
- 参加回数・月別・参加費、会場・サイト・主催・一緒に参加した人のランキング（押すと記録の一覧）、戦績のまとめ（率・到達段階・主催ごと・形式/審査方法ごと）、Giri Summary／Giri List の画像。
- JSON バックアップ・復元、自動バックアップ、最近削除した会、ストレージ表示、iCloud 同期、旧 Flutter 原本の退避。

**よくできている設計上の約束**（新しい構造でも守る）
- 任意キーの後方互換、読み込み失敗時の保存禁止、原子的な保存。
- 未入力（`nil`）と 0 の区別。分母が分からない得票率を推測しない。
- シーズン名・シーズン ID・日程の版を分ける。過去の所属・回の記録を後から書き換えない。
- 通過した後の次の段階は、ユーザーが保存するまで作らない。ルールの流れを先にまとめて作らない（0.33）。
- 監視のために表示しただけの回を参加回数に数えない。見送り・休止を参加と区別する。

## 3. 構造上の問題

問題ごとに、根拠のコード・利用者への影響・設計での扱いを示します。

### P1. `GiriEvent` の責務が多すぎる
- **根拠**：`Models.swift:462` の 84 個のキー。生の会・ネット大会・通常サイトの 1 回（`cycleKey`・`siteSeason*`・`leagueMovement` など）・組手・会の中の結果・参加者ページの同期が同じ型に入っている。
- **影響**：新しい形式に対応するたびにキーと分岐が増え、画面ごとに「この会は何か」の判定が必要になる。
- **扱い**：型は分割しません（保存互換と変更量のため）。読み取り層で「会」「大会」「サイトの回」に分けて扱います（[03](03_data_model.md)）。

### P2. 段階・回・周・組の「同じもの」を名前や用途ごとに別に持っている
- **根拠**：段階は `EventRound.stageId`（ネット）と `ResultStage`（`roundId` が空）の 2 か所。回は `EventRound`（ネット）・`StageLap`（生）・`ResultStage`（`roundId` あり）の 3 種類。組み合わせ `GiriStageBoard` は `ResultStage.id` で段階に結ぶ。段階名の照合 `giriSameStageName`（`SiteCycleLogic.swift:1467`）、同じ回のまとめ `giriRoundCleanup`（`:1517`）・`mergeDuplicateTournamentRounds`（`Store.swift:1082`）。
- **影響**：「2回戦」と「予選2回戦」のような重複が生まれ、自動でまとめる処理が必要になっている。ルールの段階と結果の段階の対応が名前頼み。
- **扱い**：段階に安定した ID を持たせ、ルールの段階とは ID で結ぶ（`ruleStageID`）。名前の照合は移行時の候補づくりだけに使う（[04](04_competition_rules.md)）。

### P3. 同じ事実を複数の場所に保存し、写し合っている
- **根拠**：
  - 回の結果と回答の結果：「提出した回答が 1 つだけで回答側が未入力の時、その回答にも入れる」（AGENTS.md 0.13）。
  - 周の点と段階の合計：`giriStageSyncedFromLaps`（`FeatureLogic.swift:2456`）。
  - 組み合わせと自分の組・相手：`giriApplyingBoard`（`FeatureLogic.swift:3171`）。
  - 最終結果と上位成績（`TournamentResult.outcome` と `standings`）、旧項目（`resultText`・`placement`・`cycleResult`・`cyclePlacement`）。
- **影響**：片方だけ直すと食い違う。どちらが正しいかを画面ごとに決めている。入力のたびに同じ値を確認・再入力することがある。
- **扱い**：正本を 1 つに決め、もう一方は表示時に算出する。手で入れた値は保存し、算出値と食い違う時は印を出す（[03](03_data_model.md) §4）。

### P4. 自分の記録と大会全体の記録が混ざっている
- **根拠**：`ResultStage` は自分の記録。他人の点は `StageLap.others`（自分の組だけ）、全体は `GiriStageBoard`（メンバーと勝ち上がりだけで点はない）。
- **影響**：他のブロックの点・全体の得点上位での通過・敗者復活の経路を残せない。自分が敗退した後の大会全体を記録しにくい。
- **扱い**：大会全体の記録を組み合わせ（`GiriBoardBlock`）の拡張として持ち、自分の記録は「全体の中の自分」と「自分だけの簡易記録」の両方を許す（[04](04_competition_rules.md) §4）。

### P5. ルールが「適用した版」ではなく、編集できるルール本体の参照になっている
- **根拠**：大会は `GiriEvent.ruleID`、サイトは `OnlineSite.seasonRuleIDs` からその時点の `store.rule(id)` を引く。シーズンの合計は今のルールの規定回答数・上位 N 回答で計算する（`Directories.swift:362`）。大会の詳細のルール表示・次の段階の候補も今のルール（`EventDetail.swift:289`・`ResultEditors.swift:1504`）。ルールを消すと参照が外れる（`Store.swift:1345`）。
- **影響**：テンプレートやルールを直すと、**終わったシーズンの平均得票率や過去の大会のルール表示が変わる**。
- **扱い**：適用した時点のルールの写し（スナップショット）を大会・シーズンに持つ（[04](04_competition_rules.md) §7）。

### P6. お題・使用・提供・回答が 1 つの記録に混ざり、作題と回答で同じお題を共有できない
- **根拠**：`ThoughtNote`（`Models.swift:864`）。作ったお題は `kind = prompts` で `used: Bool` と `eventId` だけ。回答するお題は `kind = answers` の別の記録。使用履歴・提供履歴・出題したい相手を持つ場所がない。`Thinking.swift:371` で使用済みを切り替えるだけ。
- **影響**：同じお題を複数の会で使った・提供した事実を残せない。自分のお題を自分で回答すると、お題が 2 件になる。
- **扱い**：`ThoughtNote` をお題の正本とし、使用予定・使用履歴・提供履歴を子の記録として足す（[05](05_prompts_answers.md)）。

### P7. 人の参照が名前の文字列で、名前を持つ欄が 30 前後に散らばっている
- **根拠**：参加者・主催・共催・MC・審査員・リザーバー・チームのメンバー・上位成績・段階の相手・周の相手と他人の点・組み合わせ・組手・会の中の結果・回答者・作題者・原案者・タッグの相手など。名前変更は `renamePlayer`（`Store.swift:704`）が全部を書き換える。
- **影響**：新しい欄を足した時に名前変更・統合の対象へ入れ忘れると、過去の記録が分断される（今は人手で対応）。
- **扱い**：名前キーでの識別は維持し、名前を持つ欄の一覧を 1 か所にまとめ、網羅を検査で確かめる（[03](03_data_model.md) §5）。

### P8. 通常サイトの監視用の回が、参加記録と同じ `GiriEvent` として作られる
- **根拠**：起動・前面復帰時の `ensureCurrentSiteCycles`（`Store.swift:1014`、`GiriStairApp.swift:131`）が、決めていない回も `join: false` の `GiriEvent` として作る。重複の削除 `removeDuplicateSiteCycles`（`Store.swift:1031`）、つなぎ直し `siteRelinkCandidate`（`SiteCycleLogic.swift:286`）。
- **影響**：日程を直すたびに重複・つなぎ直しが必要になり、参加記録の配列に「まだ何も決めていない回」が混ざる。
- **扱い**：決めていない回は日程の計算結果として表示・通知し、参加・見送り・記録をした時だけ `GiriEvent` を作る方向（[04](04_competition_rules.md) §8）。既存の記録は消しません。

### P9. 集計の計算が画面ごとに分かれ、母数と基準日の定義が文書になっていない
- **根拠**：参加の集計 `Sharing.swift:34` `GiriStatisticsView`、戦績のまとめ `FeatureLogic.swift:621` `giriTournamentSummary`、シーズン `SeasonAnalytics.swift`、対戦の記録 `FeatureLogic.swift:787`、プレイヤー詳細 `ProfileDetails.swift`。戦績のまとめの数値からは元の大会を開けない（`Results.swift` に一覧への遷移がない）。
- **影響**：同じ指標を別の画面で出す時に計算が食い違う恐れ。数値の根拠を確認できない。
- **扱い**：指標を定義する層（仮称 `GiriMetrics`）を作り、値と元データの一覧を一緒に返す（[06](06_analytics.md)）。

### P10. iCloud 同期で、古い版の端末が新しい項目を消す
- **根拠**：同期は文書全体の上書き（`AccountSync.swift:348`）。各モデルの `encode` は知っているキーだけを書く（例：`Models.swift:1708` 付近の `GiriDocument.encode`）。
- **影響**：新しい版で入れた項目（例：0.36 の `participantSync`）は、古い版の端末で何かを編集して同期すると消える。大きな構造（お題の使用履歴など）を足すと、失われる量が大きくなる。
- **扱い**：知らないキーを保持する読み書きと、書き込みに必要な最低の版の記録を、2 台目の端末で同期を使い始める前に入れる（[08](08_migration_risks.md) §2）。今は iPhone 1 台で同期を使っていないため、影響はありません。

### P11. 部門が「サイトに 1 つ」で、同じ回に複数部門で出る記録を表せない
- **根拠**：`OnlineSite.division`・`tagPartner`、回は `GiriEvent.tagPartner`。回の識別 `cycleKey` に部門が入っていない。
- **扱い**：回の記録に部門を持たせ、回の識別に部門を含める（必要になった時。[10](10_open_questions.md) Q11）。

### P12. お題/回答タブのお題モードへの切り替えが分かりにくい
- **根拠**：`Thinking.swift:137` のヘッダーの電球ボタンだけで切り替える。
- **扱い**：上部の常時見える切り替え（お題作成｜回答）にする（[05](05_prompts_answers.md) §10）。データ構造に依存しないので先行できます。
