/**
 * V-INSTANT（ウェアラブル一発投稿）用の共通ピュア関数ヘルパー。
 *
 * 目的:
 * - Dart 側の StreakService（lib/services/streak_service.dart）と 100% 一致する
 *   ストリーク計算・救済発動・ロールバック用スナップショット生成を提供する。
 * - Gemini AI のタスク判定結果に対する安全ガード（確信度・プライバシーリスク検証）を
 *   純粋関数として切り出し、ユニットテストで厳密に検証できるようにする。
 */

const DEFAULT_TZ_OFFSET_MINUTES = 9 * 60; // デフォルトは日本標準時 (JST: UTC+9)
const DEFAULT_CONFIDENCE_THRESHOLD = 0.85;
const DEFAULT_MAX_UNDO_WINDOW_MS = 35 * 1000; // 30秒通知遅延＋5秒の通信マージン

/**
 * 指定されたタイムゾーンオフセット（分）に基づき、YYYY-MM-DD 形式の日付文字列を返す。
 * 例: JST (+540分) の 2026-12-13 01:00 -> "2026-12-13"
 *
 * @param {Date} date
 * @param {number} tzOffsetMinutes
 * @returns {string}
 */
function formatLocalDateString(date, tzOffsetMinutes = DEFAULT_TZ_OFFSET_MINUTES) {
  const safeOffset = Number.isFinite(tzOffsetMinutes) ? tzOffsetMinutes : DEFAULT_TZ_OFFSET_MINUTES;
  const shifted = new Date(date.getTime() + safeOffset * 60 * 1000);
  const year = shifted.getUTCFullYear();
  const month = String(shifted.getUTCMonth() + 1).padStart(2, "0");
  const day = String(shifted.getUTCDate()).padStart(2, "0");
  return `${year}-${month}-${day}`;
}

/**
 * 指定タイムゾーンにおける「当日 00:00:00」の UTC Date オブジェクトを返す。
 *
 * @param {Date} date
 * @param {number} tzOffsetMinutes
 * @returns {Date}
 */
function getStartOfLocalDayUtc(date, tzOffsetMinutes = DEFAULT_TZ_OFFSET_MINUTES) {
  const safeOffset = Number.isFinite(tzOffsetMinutes) ? tzOffsetMinutes : DEFAULT_TZ_OFFSET_MINUTES;
  const offsetMs = safeOffset * 60 * 1000;
  const shifted = new Date(date.getTime() + offsetMs);
  const startUtcMs =
    Date.UTC(shifted.getUTCFullYear(), shifted.getUTCMonth(), shifted.getUTCDate()) - offsetMs;
  return new Date(startUtcMs);
}

/**
 * 指定タイムゾーンにおける「翌日 00:00:00」の UTC Date オブジェクトを返す（投稿の expiresAt 用）。
 *
 * @param {Date} date
 * @param {number} tzOffsetMinutes
 * @returns {Date}
 */
function getStartOfNextLocalDayUtc(date, tzOffsetMinutes = DEFAULT_TZ_OFFSET_MINUTES) {
  const startToday = getStartOfLocalDayUtc(date, tzOffsetMinutes);
  return new Date(startToday.getTime() + 24 * 60 * 60 * 1000);
}

/**
 * Dart 側の StreakService.calculateStreakUpdates と同一仕様のサーバー側ストリーク計算。
 * 30秒以内の誤爆取り消し（Undo）に備え、変更前の状態を undoSnapshot として返却する。
 *
 * @param {Object} params
 * @param {Object} params.userData - Firestore の users/{uid} ドキュメントデータ
 * @param {Date} params.now - 現在時刻
 * @param {number} [params.tzOffsetMinutes=540] - クライアントのタイムゾーンオフセット（分）
 * @returns {{
 *   updates: Object,
 *   result: { newStreak: number, isRecordUpdating: boolean, isRescueTriggered: boolean },
 *   isFirstPostToday: boolean,
 *   undoSnapshot: Object|null
 * }}
 */
function calculateStreakUpdatesServer({
  userData = {},
  now = new Date(),
  tzOffsetMinutes = DEFAULT_TZ_OFFSET_MINUTES,
}) {
  const today = formatLocalDateString(now, tzOffsetMinutes);
  const rawLastPostedDate = userData.lastPostedDate;
  const lastPostedDate =
    typeof rawLastPostedDate === "string"
      ? rawLastPostedDate
      : rawLastPostedDate != null
        ? String(rawLastPostedDate)
        : null;

  const currentStreak = Number.isFinite(Number(userData.streak)) ? Math.trunc(Number(userData.streak)) : 0;
  const maxStreak = Number.isFinite(Number(userData.maxStreak)) ? Math.trunc(Number(userData.maxStreak)) : 0;
  const initialProtections = Number.isFinite(Number(userData.streakProtections))
    ? Math.trunc(Number(userData.streakProtections))
    : 0;
  let currentProtections = initialProtections;

  // 今日すでに1回以上投稿済みの場合、ストリークは変化させない
  if (lastPostedDate === today) {
    return {
      updates: {},
      result: {
        newStreak: currentStreak,
        isRecordUpdating: false,
        isRescueTriggered: false,
      },
      isFirstPostToday: false,
      undoSnapshot: null,
    };
  }

  const yesterday = new Date(now.getTime() - 24 * 60 * 60 * 1000);
  const yesterdayStr = formatLocalDateString(yesterday, tzOffsetMinutes);
  const dayBeforeYesterday = new Date(now.getTime() - 2 * 24 * 60 * 60 * 1000);
  const dayBeforeYesterdayStr = formatLocalDateString(dayBeforeYesterday, tzOffsetMinutes);

  let newStreak;
  let isRescueTriggered = false;
  if (lastPostedDate === yesterdayStr) {
    // 昨日も投稿 -> ストリーク +1
    newStreak = currentStreak + 1;
  } else if (lastPostedDate === dayBeforeYesterdayStr && currentProtections > 0) {
    // 1日空いたが保護シールドあり -> シールドを1個消費してストリーク継続
    newStreak = currentStreak + 1;
    currentProtections -= 1;
  } else if (lastPostedDate === dayBeforeYesterdayStr && currentStreak > 0) {
    // 切れて1日目かつ過去ストリークあり -> 救済モード発動
    newStreak = 1;
    isRescueTriggered = true;
    currentProtections = 0;
  } else {
    // 2日以上放置または新規 -> リセットして1から開始
    newStreak = 1;
    isRescueTriggered = false;
    currentProtections = 0;
  }

  // 7日連続投稿ごとにシールド1個付与（最大2個）
  if (newStreak > 1 && newStreak % 7 === 0) {
    if (currentProtections < 2) {
      currentProtections += 1;
    }
  }

  const isRecordUpdating = newStreak > maxStreak;

  const originalRecentPostDates = Array.isArray(userData.recentPostDates)
    ? userData.recentPostDates.map((e) => String(e))
    : [];
  const nextRecentPostDates = [...originalRecentPostDates];
  if (!nextRecentPostDates.includes(today)) {
    nextRecentPostDates.push(today);
    if (nextRecentPostDates.length > 180) {
      nextRecentPostDates.shift();
    }
  }

  const updates = {
    streak: newStreak,
    streakProtections: currentProtections,
    lastPostedDate: today,
    recentPostDates: nextRecentPostDates,
    isRescueActive: isRescueTriggered,
  };
  if (isRescueTriggered) {
    updates.prevStreak = currentStreak;
  }
  if (isRecordUpdating) {
    updates.maxStreak = newStreak;
  }

  // 30秒以内の誤爆Undoで投稿前の状態へ完全復元するためのスナップショット
  const undoSnapshot = {
    streak: currentStreak,
    maxStreak: maxStreak,
    streakProtections: initialProtections,
    lastPostedDate: lastPostedDate,
    recentPostDates: originalRecentPostDates,
    isRescueActive: userData.isRescueActive === true,
    prevStreak: Number.isFinite(Number(userData.prevStreak)) ? Math.trunc(Number(userData.prevStreak)) : null,
  };

  return {
    updates,
    result: {
      newStreak,
      isRecordUpdating,
      isRescueTriggered,
    },
    isFirstPostToday: true,
    undoSnapshot,
  };
}

/**
 * Gemini API が利用できない・エラーになった際の安全なフォールバックタスク候補を選出する。
 * CameraScreen.computeEffectiveTaskName と同じ優先順位を採用する。
 *
 * @param {Array<Object>} tasks - ユーザーのタスク配列 ({ id, title, reminderTime, isCompletedToday })
 * @param {Array<string>} scheduledIds - 本日カレンダー予約されたタスクIDまたはタイトル配列
 * @returns {Object|null} 最優先候補タスク（候補が空なら null）
 */
function pickFallbackTaskCandidate(tasks = [], scheduledIds = []) {
  const safeTasks = Array.isArray(tasks)
    ? tasks.filter((t) => t && typeof t.title === "string" && t.title.trim().length > 0)
    : [];
  if (safeTasks.length === 0) return null;

  const scheduledSet = new Set((scheduledIds || []).map((s) => String(s).trim()));
  const uncompleted = safeTasks.filter((t) => !t.isCompletedToday);
  const targetList = uncompleted.length > 0 ? [...uncompleted] : [...safeTasks];

  targetList.sort((a, b) => {
    const compA = !!a.isCompletedToday;
    const compB = !!b.isCompletedToday;
    if (!compA && compB) return -1;
    if (compA && !compB) return 1;

    const schedA = scheduledSet.has(a.id) || scheduledSet.has(a.title.trim());
    const schedB = scheduledSet.has(b.id) || scheduledSet.has(b.title.trim());
    if (schedA && !schedB) return -1;
    if (!schedA && schedB) return 1;

    const titleA = a.title.trim();
    const titleB = b.title.trim();
    const isNightA = titleA.includes("感謝") || titleA.includes("振り返り") || titleA.includes("日記");
    const isNightB = titleB.includes("感謝") || titleB.includes("振り返り") || titleB.includes("日記");
    if (isNightA && !isNightB) return 1;
    if (!isNightA && isNightB) return -1;

    if (a.reminderTime && b.reminderTime) {
      return String(a.reminderTime).localeCompare(String(b.reminderTime));
    }
    if (a.reminderTime) return -1;
    if (b.reminderTime) return 1;
    return 0;
  });

  return targetList[0] || null;
}

/**
 * Gemini のタスク判定出力を検証し、「自動投稿して安全か（canAutoPost）」を決定する安全ガード。
 *
 * @param {Object|null} aiResult - Gemini の構造化JSON出力
 * @param {Array<Object>} candidateTasks - ユーザーの登録タスク候補配列
 * @param {Object} [options]
 * @param {number} [options.confidenceThreshold=0.85]
 * @returns {{
 *   matchedTaskName: string|null,
 *   matchedTaskId: string|null,
 *   confidence: number,
 *   suggestedCaption: string,
 *   privacyRisk: boolean,
 *   privacyReason: string,
 *   canAutoPost: boolean,
 *   requiresConfirmationReason: string|null
 * }}
 */
function evaluateAiMatchSafety(aiResult, candidateTasks = [], options = {}) {
  const threshold =
    typeof options.confidenceThreshold === "number"
      ? options.confidenceThreshold
      : DEFAULT_CONFIDENCE_THRESHOLD;

  const safeCandidates = Array.isArray(candidateTasks)
    ? candidateTasks.filter((t) => t && typeof t.title === "string" && t.title.trim().length > 0)
    : [];

  if (!aiResult || typeof aiResult !== "object") {
    return {
      matchedTaskName: null,
      matchedTaskId: null,
      confidence: 0,
      suggestedCaption: "",
      privacyRisk: false,
      privacyReason: "",
      canAutoPost: false,
      requiresConfirmationReason: "ai_unavailable",
    };
  }

  const rawMatched = String(aiResult.matched_task_name || aiResult.matchedTaskName || "").trim();
  const rawConfidence = Number(aiResult.confidence);
  const confidence = Number.isFinite(rawConfidence)
    ? Math.max(0, Math.min(1, rawConfidence))
    : 0;
  const privacyRisk = aiResult.privacy_risk === true || aiResult.privacyRisk === true;
  const privacyReason = String(aiResult.privacy_reason || aiResult.privacyReason || "").trim();
  const suggestedCaption = String(aiResult.suggested_caption || aiResult.suggestedCaption || "")
    .trim()
    .slice(0, 60);

  // 候補リストから完全一致 → 大文字小文字無視・空白除去一致の順でマッチング
  let matchedTask = safeCandidates.find((t) => t.title.trim() === rawMatched) || null;
  if (!matchedTask && rawMatched.length > 0) {
    const normalizedRaw = rawMatched.replace(/\s+/g, "").toLowerCase();
    matchedTask =
      safeCandidates.find(
        (t) => t.title.replace(/\s+/g, "").toLowerCase() === normalizedRaw
      ) || null;
  }

  let canAutoPost = true;
  let requiresConfirmationReason = null;

  if (privacyRisk) {
    canAutoPost = false;
    requiresConfirmationReason = "privacy_risk";
  } else if (!matchedTask) {
    canAutoPost = false;
    requiresConfirmationReason = "no_matching_task";
  } else if (confidence < threshold) {
    canAutoPost = false;
    requiresConfirmationReason = "low_confidence";
  }

  return {
    matchedTaskName: matchedTask ? matchedTask.title.trim() : null,
    matchedTaskId: matchedTask && matchedTask.id ? String(matchedTask.id) : null,
    confidence,
    suggestedCaption,
    privacyRisk,
    privacyReason,
    canAutoPost,
    requiresConfirmationReason,
  };
}

/**
 * 一発投稿の30秒以内取り消し（Undo）が許可されるかを厳密に検証する。
 *
 * @param {Object} params
 * @param {Object|null} params.postData - Firestore の投稿ドキュメントデータ
 * @param {string} params.requesterUid - リクエスト者の認証済み UID
 * @param {number} params.nowMs - 現在時刻（エポックミリ秒）
 * @param {number} [params.maxUndoWindowMs=35000] - 取り消し許容時間（ミリ秒）
 * @returns {{ allowed: boolean, reason: string|null }}
 */
function canUndoInstantPost({
  postData,
  requesterUid,
  nowMs = Date.now(),
  maxUndoWindowMs = DEFAULT_MAX_UNDO_WINDOW_MS,
}) {
  if (!postData) {
    return { allowed: false, reason: "post_not_found" };
  }
  if (!requesterUid || postData.userId !== requesterUid) {
    return { allowed: false, reason: "permission_denied" };
  }

  let createdAtMs = null;
  if (postData.createdAt && typeof postData.createdAt.toMillis === "function") {
    createdAtMs = postData.createdAt.toMillis();
  } else if (postData.createdAt instanceof Date) {
    createdAtMs = postData.createdAt.getTime();
  } else if (typeof postData.createdAt === "number") {
    createdAtMs = postData.createdAt;
  }

  if (createdAtMs === null || !Number.isFinite(createdAtMs)) {
    return { allowed: false, reason: "invalid_timestamp" };
  }

  const elapsedMs = nowMs - createdAtMs;
  if (elapsedMs > maxUndoWindowMs) {
    return { allowed: false, reason: "undo_window_expired" };
  }

  return { allowed: true, reason: null };
}

module.exports = {
  DEFAULT_TZ_OFFSET_MINUTES,
  DEFAULT_CONFIDENCE_THRESHOLD,
  DEFAULT_MAX_UNDO_WINDOW_MS,
  formatLocalDateString,
  getStartOfLocalDayUtc,
  getStartOfNextLocalDayUtc,
  calculateStreakUpdatesServer,
  pickFallbackTaskCandidate,
  evaluateAiMatchSafety,
  canUndoInstantPost,
};
