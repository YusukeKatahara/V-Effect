const assert = require("assert");
const {
  formatLocalDateString,
  getStartOfLocalDayUtc,
  getStartOfNextLocalDayUtc,
  calculateStreakUpdatesServer,
  pickFallbackTaskCandidate,
  evaluateAiMatchSafety,
  canUndoInstantPost,
} = require("./instant_post_helper");

function runTests() {
  console.log("=== Testing V-INSTANT Server Logic ===");

  // Test 1: JST 日付フォーマット・境界計算
  {
    // 2026-12-13 00:30 JST = 2026-12-12 15:30 UTC
    const now = new Date("2026-12-12T15:30:00.000Z");
    assert.strictEqual(formatLocalDateString(now, 540), "2026-12-13");
    assert.strictEqual(
      getStartOfLocalDayUtc(now, 540).toISOString(),
      "2026-12-12T15:00:00.000Z"
    );
    assert.strictEqual(
      getStartOfNextLocalDayUtc(now, 540).toISOString(),
      "2026-12-13T15:00:00.000Z"
    );
    console.log("✔ Test 1 Passed: JST local date and day boundary calculations.");
  }

  // Test 2: ストリーク通常継続（昨日投稿済み -> +1 & スナップショット生成）
  {
    const now = new Date("2026-12-13T01:00:00.000Z"); // 2026-12-13 10:00 JST
    const res = calculateStreakUpdatesServer({
      userData: {
        streak: 6,
        maxStreak: 6,
        streakProtections: 0,
        lastPostedDate: "2026-12-12",
        recentPostDates: ["2026-12-11", "2026-12-12"],
        isRescueActive: false,
      },
      now,
      tzOffsetMinutes: 540,
    });
    assert.strictEqual(res.isFirstPostToday, true);
    assert.strictEqual(res.result.newStreak, 7);
    assert.strictEqual(res.result.isRecordUpdating, true);
    assert.strictEqual(res.updates.streakProtections, 1); // 7日連続でシールド+1
    assert.strictEqual(res.updates.maxStreak, 7);
    assert.strictEqual(res.updates.lastPostedDate, "2026-12-13");
    assert.deepStrictEqual(res.undoSnapshot, {
      streak: 6,
      maxStreak: 6,
      streakProtections: 0,
      lastPostedDate: "2026-12-12",
      recentPostDates: ["2026-12-11", "2026-12-12"],
      isRescueActive: false,
      prevStreak: null,
    });
    console.log("✔ Test 2 Passed: Consecutive streak +1, 7-day shield grant, and undo snapshot.");
  }

  // Test 3: 同日2回目投稿 -> ストリーク不変 & undoSnapshot = null
  {
    const now = new Date("2026-12-13T05:00:00.000Z");
    const res = calculateStreakUpdatesServer({
      userData: {
        streak: 10,
        maxStreak: 15,
        streakProtections: 1,
        lastPostedDate: "2026-12-13",
      },
      now,
      tzOffsetMinutes: 540,
    });
    assert.strictEqual(res.isFirstPostToday, false);
    assert.deepStrictEqual(res.updates, {});
    assert.strictEqual(res.result.newStreak, 10);
    assert.strictEqual(res.undoSnapshot, null);
    console.log("✔ Test 3 Passed: Second post on same day keeps streak unchanged.");
  }

  // Test 4: 1日空いた + シールドあり -> シールド消費で継続
  {
    const now = new Date("2026-12-13T01:00:00.000Z");
    const res = calculateStreakUpdatesServer({
      userData: {
        streak: 12,
        maxStreak: 12,
        streakProtections: 2,
        lastPostedDate: "2026-12-11",
      },
      now,
      tzOffsetMinutes: 540,
    });
    assert.strictEqual(res.result.newStreak, 13);
    assert.strictEqual(res.updates.streakProtections, 1);
    assert.strictEqual(res.updates.isRescueActive, false);
    console.log("✔ Test 4 Passed: Shield consumed on 1-day gap to preserve streak.");
  }

  // Test 5: 1日空いた + シールドなし + 過去ストリークあり -> 救済モード発動
  {
    const now = new Date("2026-12-13T01:00:00.000Z");
    const res = calculateStreakUpdatesServer({
      userData: {
        streak: 25,
        maxStreak: 25,
        streakProtections: 0,
        lastPostedDate: "2026-12-11",
      },
      now,
      tzOffsetMinutes: 540,
    });
    assert.strictEqual(res.result.newStreak, 1);
    assert.strictEqual(res.result.isRescueTriggered, true);
    assert.strictEqual(res.updates.isRescueActive, true);
    assert.strictEqual(res.updates.prevStreak, 25);
    assert.strictEqual(res.undoSnapshot.streak, 25);
    console.log("✔ Test 5 Passed: Rescue mode triggered on 1-day gap without shield.");
  }

  // Test 6: 2日以上放置 -> 救済なし完全リセット
  {
    const now = new Date("2026-12-13T01:00:00.000Z");
    const res = calculateStreakUpdatesServer({
      userData: {
        streak: 25,
        maxStreak: 25,
        streakProtections: 1,
        lastPostedDate: "2026-12-10",
      },
      now,
      tzOffsetMinutes: 540,
    });
    assert.strictEqual(res.result.newStreak, 1);
    assert.strictEqual(res.updates.isRescueActive, false);
    assert.strictEqual(res.updates.streakProtections, 0);
    console.log("✔ Test 6 Passed: Full reset without rescue after 2+ missed days.");
  }

  // Test 7: AI安全ガード（高確信＆安全 / 低確信 / プライバシー危険 / 候補外タスク / AIエラー）
  {
    const candidates = [
      { id: "t1", title: "筋トレ" },
      { id: "t2", title: "読書" },
    ];

    // 7a. 85%以上＆安全 -> canAutoPost = true
    const ok = evaluateAiMatchSafety(
      {
        matched_task_name: "筋トレ",
        confidence: 0.92,
        suggested_caption: "今日も追い込んだ🔥",
        privacy_risk: false,
        privacy_reason: "",
      },
      candidates
    );
    assert.strictEqual(ok.canAutoPost, true);
    assert.strictEqual(ok.matchedTaskName, "筋トレ");
    assert.strictEqual(ok.matchedTaskId, "t1");

    // 7b. 低確信度 (0.70 < 0.85) -> canAutoPost = false
    const lowConf = evaluateAiMatchSafety(
      {
        matched_task_name: "読書",
        confidence: 0.70,
        suggested_caption: "",
        privacy_risk: false,
        privacy_reason: "",
      },
      candidates
    );
    assert.strictEqual(lowConf.canAutoPost, false);
    assert.strictEqual(lowConf.requiresConfirmationReason, "low_confidence");

    // 7c. プライバシー危険（確信度99%でも必ずブロック）
    const risk = evaluateAiMatchSafety(
      {
        matched_task_name: "読書",
        confidence: 0.99,
        suggested_caption: "",
        privacy_risk: true,
        privacy_reason: "PC画面にパスワードが写っています",
      },
      candidates
    );
    assert.strictEqual(risk.canAutoPost, false);
    assert.strictEqual(risk.requiresConfirmationReason, "privacy_risk");

    // 7d. 候補リストに存在しないタスク名 -> canAutoPost = false
    const unknown = evaluateAiMatchSafety(
      {
        matched_task_name: "存在しないタスク",
        confidence: 0.95,
        suggested_caption: "",
        privacy_risk: false,
        privacy_reason: "",
      },
      candidates
    );
    assert.strictEqual(unknown.canAutoPost, false);
    assert.strictEqual(unknown.requiresConfirmationReason, "no_matching_task");

    // 7e. AI結果が null（障害時） -> canAutoPost = false
    const failed = evaluateAiMatchSafety(null, candidates);
    assert.strictEqual(failed.canAutoPost, false);
    assert.strictEqual(failed.requiresConfirmationReason, "ai_unavailable");
    console.log("✔ Test 7 Passed: AI safety guard covers all auto-post and confirmation boundaries.");
  }

  // Test 8: フォールバック優先順位（未完了・予約・締めくくり系後回し・時刻順）
  {
    const picked = pickFallbackTaskCandidate(
      [
        { id: "1", title: "感謝を伝える", isCompletedToday: false, reminderTime: "07:00" },
        { id: "2", title: "朝ラン", isCompletedToday: true, reminderTime: "06:00" },
        { id: "3", title: "英語勉強", isCompletedToday: false, reminderTime: "09:00" },
        { id: "4", title: "筋トレ", isCompletedToday: false, reminderTime: "18:00" },
      ],
      ["4"] // 筋トレが本日予約済み
    );
    assert.strictEqual(picked.title, "筋トレ");
    console.log("✔ Test 8 Passed: Fallback task candidate priority matches CameraScreen.");
  }

  // Test 9: 30秒 Undo 判定（期限内 / 期限切れ / 他人UID）
  {
    const baseMs = 1700000000000;
    const postData = { userId: "uid_owner", createdAt: baseMs };

    const within = canUndoInstantPost({
      postData,
      requesterUid: "uid_owner",
      nowMs: baseMs + 25000,
    });
    assert.strictEqual(within.allowed, true);

    const expired = canUndoInstantPost({
      postData,
      requesterUid: "uid_owner",
      nowMs: baseMs + 36000,
    });
    assert.strictEqual(expired.allowed, false);
    assert.strictEqual(expired.reason, "undo_window_expired");

    const otherUser = canUndoInstantPost({
      postData,
      requesterUid: "uid_attacker",
      nowMs: baseMs + 5000,
    });
    assert.strictEqual(otherUser.allowed, false);
    assert.strictEqual(otherUser.reason, "permission_denied");
    console.log("✔ Test 9 Passed: 30s undo ownership and window enforcement.");
  }

  console.log("=== All V-INSTANT Server Logic Tests Passed! ===");
}

runTests();
