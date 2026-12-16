# iPhone版のSwiftUI移行（0.4.0）

Flutterの画面を調整してもLiveStairとの差が残ったため、ユーザーの指示によりiPhone版をSwift／SwiftUIへ切り替えます。Android版のFlutterコードは残します。

## 移植元

LiveStair `074206d2d92cefdf6e1a076900ed7af807ae1eb8`（2026-10-29の参照時点のmain）を読み取りました。LiveStair本体は一切変更しません。

- CommonUI.swift：テーマ、字体、AppCardSectionTitle、AppIndexHeaderCard、row背景、card、Form/Listの設定、検索、メニュー、保存時フィードバック。
- ContentView.swift：TabView、メイン見出し、一覧の検索・セグメント・条件行、カレンダーの年月操作。
- EventBasicEditor.swift：FormとPicker、入力ラベル、日時入力。
- LiveDetailView.swift・LiveListEventCard.swift：一覧カードと詳細行。
- JapaneseHolidays.swift：祝日規則を移植。
- TicketScheduleViews.swift・TicketScheduleGroups.swift：日程依存の参照。
- SettingsView.swift・VenueDetailView.swift・ArtistDetailView.swift・ScreenshotView.swift・LiveListShareView.swift：設定・各一覧／詳細・共有の参照。

音楽専用モデル等への依存を取り除き、GiriStairの生／ネット・通常／大会・日程・結果・思考へ接続します。iPhoneではFlutterの描画エンジンやUIKit bridgeを使いません。

## アプリとデータ

- native/GiriStairがiPhone本体。生成プロジェクトnative/GiriStair.xcodeprojはgit管理せず、.ci/native_project.pyとXcodeGenから生成。
- Bundle IDは既存のcom.livestair.giristair。同じアプリとして更新し、同じDocuments/giristair.jsonを読みます。
- schemaVersionは1。Flutterのキー、enum raw値、文字列ID、ISO日時、日付だけのeventDate、base64画像を保持します。
- 最初のnative書込前に読み込んだ原本をgiristair.flutter-v1.jsonへ退避。既存.bakと原子的writeを維持。読み込み失敗中は通常の保存を禁止します。
- JSONのバックアップと明示的な復元も継続。会・日程の削除で思考本文を失いません。
- 標準のSwiftUIの実装に合わせ、最低iOSはLiveStairと同じ18.1へ変更。旧Flutter版は15.5以降でした。
- native確認用バージョンは0.4.0。Codemagicの連番を引き続きbuild numberに使います。

## 確認方法

1. Pythonのnative生成テスト。
2. 実際のSwiftモデル・ストア・日程をコンパイルするnative/Tests/DomainRegression.swift。旧JSON・日時・原本退避・不正データ・書込失敗・周期重複・名前変更・結果区分を検証。
3. GitHub ActionsでSwiftUIアプリをiOS SDKでコンパイル。
4. Codemagicの「3. iPhone確認用（TestFlightへアップロード）」で端末へ渡す。細かな表示と操作は端末で確認。

毎回のスクリーンショット撮影は必須工程にしません。以前のFlutter撮影ワークフローは手動起動に限定します。SwiftUI版の見た目の完全一致やTestFlight実機確認を、自動コンパイル成功だけでは断定しません。

日時カレンダーの内容はLiveStair由来ですが、任意日時の共通行ではポップオーバーに載せています（元の登録画面は下部overlay）。その他のGiri固有機能の項目や順序は保持します。

## 0.4内の全体照合（2026-10-30）

共通部品に加え、画面側に残っていた個別の余白・太さ・時刻幅を照合しました。対象は登録／詳細／日程編集、一覧／カレンダー、戦績、思考、設定、プレイヤー／会場、集計履歴、共有一覧です。UI日時を文脈別のDatePresentationへ集約し、祝日ルールは内容を変えずFoundationファイルへ分離しました。保存モデル・ストア・日程計算は変更していません。アイコンは10月30日の新原本に更新しました。

## 一覧・戦績・お題/回答の絞り込み

今回の参照元は LiveStair の `3bb51eb194b298e389b27c344d4c2e197909b947` です。参照のみで、LiveStair のファイルは変更していません。

- ContentView.swift の一覧の「表示・絞り込み」、条件の要約、rebuildLiveListFacetCache の候補の作り方を参照。年・会場・主催者・段階の候補にはほかの条件を適用し、参加者の候補には選択済みの全員が参加した会を使います。GiriStair の形式の切り替えは開閉できるカードの外に置き、共通の AppHeaderCollapseButton と AppHeaderConditionSummary を使います。
- ContentView.swift と TabDoubleTapTracker.swift の同じタブの連続タップによる解除を参照。入力・条件のある時だけ確認し、登録・一覧・戦績・お題/回答で対象を分けます。
- SettingsView.swift のプロフィールとサポートの行を参照。規約と問い合わせはそれぞれのリンク先を保ち、ほかの設定項目と同じ文字色で表示します。

## お題のコピーと回答の並び

LiveStair の `ded7e19290e673722f2b97add21f6761c7eb1865` を参照しました。OCRReviewTheme.swift のコピー後のチェック表示と ContentView.swift の「新しい順」の表記を使い、GiriStair の既存のピンの隣と回答の並びメニューに追加しました。
