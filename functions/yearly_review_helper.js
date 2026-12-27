/**
 * V-REWIND（年間振り返り）サーバー側集計・アーキタイプ判定の純粋ロジック
 *
 * Cloud Functions (index.js) から呼び出されるほか、
 * Node.js 単体テスト (test_yearly_review_logic.js) で副作用なく検証できます。
 */

const DEFAULT_TZ_OFFSET_MINUTES = 9 * 60; // Asia/Tokyo (UTC+9)
const MAX_MOSAIC_IMAGES = 12;
const MAX_FLASHBACK_PHOTOS = 24;
const MAX_TOP_BGMS = 8;
const YEARLY_REVIEW_SCHEMA_VERSION = 3;

/**
 * Date または Firestore Timestamp / ISO文字列 / ミリ秒を Date に安全変換する
 * @param {any} value
 * @returns {Date|null}
 */
function toDateSafe(value) {
  if (!value) return null;
  if (value instanceof Date) {
    return Number.isNaN(value.getTime()) ? null : value;
  }
  if (typeof value.toDate === "function") {
    const d = value.toDate();
    return d instanceof Date && !Number.isNaN(d.getTime()) ? d : null;
  }
  if (typeof value === "number") {
    const d = new Date(value);
    return Number.isNaN(d.getTime()) ? null : d;
  }
  if (typeof value === "string") {
    const d = new Date(value);
    return Number.isNaN(d.getTime()) ? null : d;
  }
  return null;
}

/**
 * 指定タイムゾーンオフセット（分）を適用したローカル表現の Date（UTCフィールドで読める）を返す
 * @param {Date} utcDate
 * @param {number} tzOffsetMinutes
 * @returns {Date}
 */
function shiftToLocalDate(utcDate, tzOffsetMinutes = DEFAULT_TZ_OFFSET_MINUTES) {
  const offset = Number.isFinite(tzOffsetMinutes) ? tzOffsetMinutes : DEFAULT_TZ_OFFSET_MINUTES;
  return new Date(utcDate.getTime() + offset * 60 * 1000);
}

/**
 * ローカル日付文字列 "YYYY-MM-DD" を返す
 * @param {Date} utcDate
 * @param {number} tzOffsetMinutes
 * @returns {string}
 */
function formatLocalYmd(utcDate, tzOffsetMinutes = DEFAULT_TZ_OFFSET_MINUTES) {
  const local = shiftToLocalDate(utcDate, tzOffsetMinutes);
  const y = local.getUTCFullYear();
  const m = String(local.getUTCMonth() + 1).padStart(2, "0");
  const d = String(local.getUTCDate()).padStart(2, "0");
  return `${y}-${m}-${d}`;
}

/**
 * ローカル時刻文字列 "HH:mm" を返す
 * @param {Date} utcDate
 * @param {number} tzOffsetMinutes
 * @returns {string}
 */
function formatLocalHm(utcDate, tzOffsetMinutes = DEFAULT_TZ_OFFSET_MINUTES) {
  const local = shiftToLocalDate(utcDate, tzOffsetMinutes);
  const hh = String(local.getUTCHours()).padStart(2, "0");
  const mm = String(local.getUTCMinutes()).padStart(2, "0");
  return `${hh}:${mm}`;
}

/**
 * 対象年の開始・終了の UTC Date 境界を返す
 * @param {number} year
 * @param {number} tzOffsetMinutes
 * @returns {{ startUtc: Date, endUtc: Date }}
 */
function getYearUtcBounds(year, tzOffsetMinutes = DEFAULT_TZ_OFFSET_MINUTES) {
  const offsetMs = (Number.isFinite(tzOffsetMinutes) ? tzOffsetMinutes : DEFAULT_TZ_OFFSET_MINUTES) * 60 * 1000;
  const startUtc = new Date(Date.UTC(year, 0, 1, 0, 0, 0, 0) - offsetMs);
  const endUtc = new Date(Date.UTC(year, 11, 31, 23, 59, 59, 999) - offsetMs);
  return { startUtc, endUtc };
}

/**
 * 現在時刻が対象年の終了後（確定版を生成可能か）を判定する
 * @param {number} year
 * @param {Date} nowUtc
 * @param {number} tzOffsetMinutes
 * @returns {boolean}
 */
function isYearFinalized(year, nowUtc = new Date(), tzOffsetMinutes = DEFAULT_TZ_OFFSET_MINUTES) {
  const { endUtc } = getYearUtcBounds(year, tzOffsetMinutes);
  return nowUtc.getTime() > endUtc.getTime();
}

/**
 * YYYY-MM-DD のソート済みユニーク配列から最長連続日数を算出する
 * @param {string[]} sortedUniqueYmds
 * @returns {number}
 */
function calculateLongestStreakFromDates(sortedUniqueYmds) {
  if (!Array.isArray(sortedUniqueYmds) || sortedUniqueYmds.length === 0) {
    return 0;
  }
  let maxStreak = 1;
  let currentStreak = 1;
  for (let i = 1; i < sortedUniqueYmds.length; i++) {
    const prev = Date.parse(`${sortedUniqueYmds[i - 1]}T00:00:00Z`);
    const curr = Date.parse(`${sortedUniqueYmds[i]}T00:00:00Z`);
    const diffDays = Math.round((curr - prev) / (24 * 60 * 60 * 1000));
    if (diffDays === 1) {
      currentStreak += 1;
      if (currentStreak > maxStreak) {
        maxStreak = currentStreak;
      }
    } else if (diffDays > 1) {
      currentStreak = 1;
    }
  }
  return maxStreak;
}

/**
 * 投稿の絵文字リアクション数を安全に算出する
 * @param {Object} post
 * @returns {number}
 */
function countEmojiReactions(post) {
  const userReactions = post && typeof post.userReactions === "object" && post.userReactions !== null
    ? post.userReactions
    : {};
  const mapCount = Object.values(userReactions).filter((v) => v && v !== "🔥").length;
  const listCount = Array.isArray(post?.emojiReactedUserIds) ? post.emojiReactedUserIds.length : 0;
  return Math.max(mapCount, listCount);
}

/**
 * 時間帯区分を返す
 * @param {number} hour 0-23
 * @returns {"morning"|"afternoon"|"evening"|"lateNight"}
 */
function classifyTimeRange(hour) {
  if (hour >= 5 && hour < 12) return "morning";
  if (hour >= 12 && hour < 18) return "afternoon";
  if (hour >= 18 && hour < 24) return "evening";
  return "lateNight";
}

/**
 * 代表投稿のスナップショットオブジェクトを生成する
 * @param {Object} post
 * @param {number} tzOffsetMinutes
 */
function buildHighlightPostSnapshot(post, tzOffsetMinutes) {
  if (!post) return null;
  const createdAt = toDateSafe(post.createdAt);
  const emojiList = [];
  if (post.userReactions && typeof post.userReactions === "object") {
    for (const val of Object.values(post.userReactions)) {
      if (typeof val === "string" && val.trim().length > 0 && val !== "🔥") {
        if (!emojiList.includes(val)) emojiList.push(val);
      }
    }
  }
  return {
    postId: String(post.id || ""),
    imageUrl: post.imageUrl || post.thumbnailUrl || null,
    thumbnailUrl: post.thumbnailUrl || post.imageUrl || null,
    taskName: String(post.taskName || "Hero Task"),
    caption: post.caption ? String(post.caption) : null,
    createdAtIso: createdAt ? createdAt.toISOString() : null,
    dateYmd: createdAt ? formatLocalYmd(createdAt, tzOffsetMinutes) : null,
    reactionCount: Number(post.reactionCount) || 0,
    emojiCount: countEmojiReactions(post),
    topEmojis: emojiList.slice(0, 6),
    bgmUrl: post.bgmUrl ? String(post.bgmUrl) : null,
    bgmTitle: post.bgmTitle ? String(post.bgmTitle) : null,
    bgmArtist: post.bgmArtist ? String(post.bgmArtist) : null,
    bgmArtworkUrl: post.bgmArtworkUrl ? String(post.bgmArtworkUrl) : null,
  };
}

/**
 * モザイク用の写真URLを月バランス＆リアクション優先で最大12枚選出する
 * @param {Array<Object>} publicImagePosts
 * @param {number} tzOffsetMinutes
 * @returns {string[]}
 */
function selectMosaicImages(publicImagePosts, tzOffsetMinutes) {
  if (!publicImagePosts.length) return [];

  // 各月で最も反応の良かった1枚を先に拾い、1年の彩りを表現する
  const byMonth = new Map();
  for (const post of publicImagePosts) {
    const createdAt = toDateSafe(post.createdAt);
    if (!createdAt) continue;
    const month = shiftToLocalDate(createdAt, tzOffsetMinutes).getUTCMonth();
    const score = (Number(post.reactionCount) || 0) + countEmojiReactions(post) * 3;
    const existing = byMonth.get(month);
    if (!existing || score > existing.score) {
      byMonth.set(month, { post, score });
    }
  }

  const selected = [];
  const usedUrls = new Set();

  // 月順（1月→12月）で代表写真をピックアップ
  const months = [...byMonth.keys()].sort((a, b) => a - b);
  for (const m of months) {
    const url = byMonth.get(m).post.thumbnailUrl || byMonth.get(m).post.imageUrl;
    if (url && !usedUrls.has(url)) {
      usedUrls.add(url);
      selected.push(url);
    }
    if (selected.length >= MAX_MOSAIC_IMAGES) return selected;
  }

  // 12枚に満たない分は、リアクション数が高い順に補完
  const sortedByScore = [...publicImagePosts].sort((a, b) => {
    const scoreA = (Number(a.reactionCount) || 0) + countEmojiReactions(a) * 3;
    const scoreB = (Number(b.reactionCount) || 0) + countEmojiReactions(b) * 3;
    if (scoreB !== scoreA) return scoreB - scoreA;
    const dateA = toDateSafe(a.createdAt)?.getTime() || 0;
    const dateB = toDateSafe(b.createdAt)?.getTime() || 0;
    return dateB - dateA;
  });

  for (const post of sortedByScore) {
    const url = post.thumbnailUrl || post.imageUrl;
    if (url && !usedUrls.has(url)) {
      usedUrls.add(url);
      selected.push(url);
    }
    if (selected.length >= MAX_MOSAIC_IMAGES) break;
  }

  return selected;
}

/**
 * フラッシュバック・リール用に最大24枚の公開写真スナップショットを
 * 月バランスよく抽出し、時系列昇順（1月→12月）で返す
 * （プライバシー保護のため呼び出し元で isSecret を事前除外すること）
 * @param {Array<Object>} publicImagePosts
 * @param {number} tzOffsetMinutes
 * @returns {Array<{postId: string, imageUrl: string, thumbnailUrl: string, dateYmd: string|null, taskName: string, caption: string|null}>}
 */
function selectFlashbackPhotos(publicImagePosts, tzOffsetMinutes) {
  if (!Array.isArray(publicImagePosts) || publicImagePosts.length === 0) {
    return [];
  }

  // 月ごとにスコア順（リアクション＋絵文字＋キャプション有無）でバケット化
  const buckets = new Map();
  for (const post of publicImagePosts) {
    const createdAt = toDateSafe(post.createdAt);
    if (!createdAt) continue;
    const url = post.imageUrl || post.thumbnailUrl;
    if (!url) continue;
    const month = shiftToLocalDate(createdAt, tzOffsetMinutes).getUTCMonth();
    const captionBonus = post.caption && String(post.caption).trim().length > 0 ? 2 : 0;
    const score = (Number(post.reactionCount) || 0) + countEmojiReactions(post) * 3 + captionBonus;
    if (!buckets.has(month)) buckets.set(month, []);
    buckets.get(month).push({ post, createdAt, score });
  }

  for (const arr of buckets.values()) {
    arr.sort((a, b) => {
      if (b.score !== a.score) return b.score - a.score;
      return b.createdAt.getTime() - a.createdAt.getTime();
    });
  }

  // 各月からラウンドロビンで均等に最大24枚をピックアップ
  const months = [...buckets.keys()].sort((a, b) => a - b);
  const picked = [];
  const usedUrls = new Set();
  let round = 0;
  while (picked.length < MAX_FLASHBACK_PHOTOS) {
    let addedInRound = false;
    for (const m of months) {
      const list = buckets.get(m);
      if (round < list.length) {
        const entry = list[round];
        const url = entry.post.imageUrl || entry.post.thumbnailUrl;
        if (url && !usedUrls.has(url)) {
          usedUrls.add(url);
          picked.push(entry);
          addedInRound = true;
          if (picked.length >= MAX_FLASHBACK_PHOTOS) break;
        }
      }
    }
    if (!addedInRound) break;
    round += 1;
  }

  // 映画のフラッシュバックとして1月→12月の時系列順に並べ替える
  picked.sort((a, b) => a.createdAt.getTime() - b.createdAt.getTime());

  return picked.map(({ post, createdAt }) => {
    const rawCaption = post.caption ? String(post.caption).trim() : "";
    const trimmedCaption = rawCaption.length > 60 ? `${rawCaption.slice(0, 59)}…` : rawCaption;
    return {
      postId: String(post.id || ""),
      imageUrl: String(post.imageUrl || post.thumbnailUrl),
      thumbnailUrl: String(post.thumbnailUrl || post.imageUrl),
      dateYmd: formatLocalYmd(createdAt, tzOffsetMinutes),
      taskName: String(post.taskName || "Hero Task"),
      caption: trimmedCaption.length > 0 ? trimmedCaption : null,
    };
  });
}

/**
 * ノーギルト設計の4段階コレクタブル・レアリティ等級を判定する
 * （低投稿ユーザーも誇りを持てるよう、最低ランクも "ignited" と命名）
 * @param {{ totalPosts?: number, maxStreakInYear?: number }} stats
 * @returns {"mythic"|"platinum"|"gold"|"ignited"}
 */
function determineRarityTier(stats = {}) {
  const totalPosts = Number(stats.totalPosts) || 0;
  const maxStreak = Number(stats.maxStreakInYear) || 0;
  if (totalPosts >= 150 || maxStreak >= 30) return "mythic";
  if (totalPosts >= 50 || maxStreak >= 14) return "platinum";
  if (totalPosts >= 10) return "gold";
  return "ignited";
}

/**
 * 集計結果から決定論的に8種類のアーキタイプ（2026年の称号）を決定する
 * @param {Object} stats
 * @returns {{ id: string, titleEn: string, titleJa: string, subtitleEn: string, subtitleJa: string }}
 */
function determineArchetype(stats) {
  const catalog = {
    spark_igniter: {
      id: "spark_igniter",
      titleEn: "SPARK IGNITER",
      titleJa: "始まりの点火者",
      subtitleEn: "You broke through the hardest wall of all: Day One.",
      subtitleJa: "最も高い壁である「最初の一歩」を打ち破った挑戦者。",
    },
    iron_phoenix: {
      id: "iron_phoenix",
      titleEn: "IRON PHOENIX",
      titleJa: "不屈の不死鳥",
      subtitleEn: "No setback could extinguish your flame.",
      subtitleJa: "何度でも立ち上がり、炎を燃やし続けた不屈の魂。",
    },
    flamekeeper: {
      id: "flamekeeper",
      titleEn: "FLAMEKEEPER",
      titleJa: "炎の守護者",
      subtitleEn: "Your cheers lit up the path for everyone around you.",
      subtitleJa: "仲間の背中を熱いVFIREで押し続けた、最高の応援者。",
    },
    dawnbreaker: {
      id: "dawnbreaker",
      titleEn: "DAWNBREAKER",
      titleJa: "暁の開拓者",
      subtitleEn: "You claimed your victories while the world was still waking.",
      subtitleJa: "世界が動き出す前に、すでに勝利を掴み取っていた朝型の開拓者。",
    },
    midnight_architect: {
      id: "midnight_architect",
      titleEn: "MIDNIGHT ARCHITECT",
      titleJa: "静寂の設計者",
      subtitleEn: "In the quiet hours of the night, you built your future.",
      subtitleJa: "夜の静けさの中で、揺るぎない未来を設計し続けた職人。",
    },
    silent_titan: {
      id: "silent_titan",
      titleEn: "SILENT TITAN",
      titleJa: "静かなる巨人",
      subtitleEn: "Unwavering focus on the craft that matters most.",
      subtitleJa: "ブレない一点集中で、静かに圧倒的な積み上げを成し遂げた巨人。",
    },
    iron_athlete: {
      id: "iron_athlete",
      titleEn: "IRON ATHLETE",
      titleJa: "鋼の鍛錬者",
      subtitleEn: "Sweat, discipline, and relentless physical evolution.",
      subtitleJa: "汗と規律で限界を更新し続けた、揺るぎない鍛錬者。",
    },
    knowledge_seeker: {
      id: "knowledge_seeker",
      titleEn: "KNOWLEDGE SEEKER",
      titleJa: "知の探究者",
      subtitleEn: "Every single session sharpened your mind and craft.",
      subtitleJa: "日々の学びと創造で、昨日の自分を塗り替え続けた探究者。",
    },
  };

  if (!stats || stats.totalPosts < 10) {
    return catalog.spark_igniter;
  }

  // 1. 不死鳥：救済復活を経験、または年間最長ストリーク30日以上
  if ((stats.rescueRevivedCount || 0) >= 1 || (stats.maxStreakInYear || 0) >= 30) {
    return catalog.iron_phoenix;
  }

  // 2. 炎の守護者：送ったVFIREが200回以上かつ受け取りの1.3倍以上、または仲間救済参加あり
  if (
    (stats.helpedRescueCount || 0) >= 1 ||
    ((stats.totalVFireSent || 0) >= 200 &&
      (stats.totalVFireSent || 0) >= (stats.totalVFireReceived || 0) * 1.3)
  ) {
    return catalog.flamekeeper;
  }

  // 3. 時間帯の強烈な個性（朝5:00-10:59が45%以上、または21:00-4:59が50%以上）
  const morningRatio = stats.earlyMorningRatio || 0;
  const nightRatio = stats.lateNightRatio || 0;
  if (morningRatio >= 0.45) {
    return catalog.dawnbreaker;
  }
  if (nightRatio >= 0.5) {
    return catalog.midnight_architect;
  }

  // 4. 静かなる巨人：秘密の特訓比率が35%以上、または1位タスク比率が70%以上
  const secretRatio = stats.totalPosts > 0 ? (stats.secretPostsCount || 0) / stats.totalPosts : 0;
  const topTaskShare = stats.topTasks && stats.topTasks.length > 0 ? stats.topTasks[0].sharePercent : 0;
  if (secretRatio >= 0.35 || topTaskShare >= 70) {
    return catalog.silent_titan;
  }

  // 5. AIカテゴリ傾向
  const topCategory = stats.categoryBreakdown && stats.categoryBreakdown.length > 0
    ? stats.categoryBreakdown[0].category
    : null;
  if (topCategory === "ワークアウト") {
    return catalog.iron_athlete;
  }
  if (topCategory === "学習" || topCategory === "仕事") {
    return catalog.knowledge_seeker;
  }

  // フォールバック：時間帯に応じて最も似合う称号を付与
  if (stats.goldenTimeRange === "morning") {
    return catalog.dawnbreaker;
  }
  if (stats.goldenTimeRange === "evening" || stats.goldenTimeRange === "lateNight") {
    return catalog.midnight_architect;
  }
  return catalog.silent_titan;
}

/**
 * Gemini API が利用できない・失敗した場合の高品質フォールバック総評を生成する
 * @param {Object} stats
 * @param {Object} archetype
 * @returns {{ narrativeJa: string, narrativeEn: string, nextYearThemeJa: string, nextYearThemeEn: string }}
 */
function buildFallbackNarrative(stats, archetype) {
  const year = stats.year || 2026;
  const nextYear = year + 1;
  const topTask = stats.topTasks && stats.topTasks.length > 0 ? stats.topTasks[0].name : null;

  if (stats.totalPosts <= 0) {
    return {
      narrativeJa: `${year}年の幕引きは、まだこれから。たった1枚の証拠写真が、${nextYear}年の大きなうねりの起点になります。`,
      narrativeEn: `${year} isn't over yet. One single proof photo can ignite the momentum for all of ${nextYear}.`,
      nextYearThemeJa: "まずは1日2分、最初の火を灯す",
      nextYearThemeEn: "Start with 2 minutes and spark your first flame",
      cardOneLinerJa: "物語は、最初の一枚から動き出す。",
      cardOneLinerEn: "Every legend begins with a single spark.",
    };
  }

  if (stats.mode === "prologue") {
    const taskPartJa = topTask ? `『${topTask}』から始まった` : "";
    const taskPartEn = topTask ? `Starting with "${topTask}", ` : "";
    return {
      narrativeJa: `${taskPartJa}あなたの${stats.totalPosts}回の勝利は、最も難しい「最初の一歩」を超えた確かな証明です。${year}年に灯したこの小さな火種が、${nextYear}年のあなたを大きく進化させます。`,
      narrativeEn: `${taskPartEn}your ${stats.totalPosts} victories prove you conquered the hardest step of all—beginning. The spark you lit in ${year} is ready to roar in ${nextYear}.`,
      nextYearThemeJa: topTask ? `『${topTask}』を最初の7日間つなぐ` : "週3回の小さな勝利を積み上げる",
      nextYearThemeEn: topTask ? `Carry "${topTask}" through your first 7-day streak` : "Stack 3 small victories every week",
      cardOneLinerJa: "最初の一歩を超えた、覚醒の序章。",
      cardOneLinerEn: "Day One conquered. The fire has begun.",
    };
  }

  const taskMentionJa = topTask ? `『${topTask}』を軸に` : "";
  const taskMentionEn = topTask ? `Anchored by "${topTask}", ` : "";
  const streakMentionJa = stats.maxStreakInYear >= 3 ? `最長${stats.maxStreakInYear}日連続という揺るぎないリズムを刻み、` : "";
  const streakMentionEn = stats.maxStreakInYear >= 3 ? `forging a ${stats.maxStreakInYear}-day streak and ` : "";

  return {
    narrativeJa: `${taskMentionJa}${stats.activeDays}日間にわたり計${stats.totalPosts}回の勝利を積み上げた${year}年。${streakMentionJa}あなたはまさに「${archetype.titleJa}」として、昨日の自分を超え続けました。`,
    narrativeEn: `${taskMentionEn}you showed up across ${stats.activeDays} days for ${stats.totalPosts} victories in ${year}, ${streakMentionEn}proving yourself a true ${archetype.titleEn}.`,
    nextYearThemeJa: topTask ? `『${topTask}』を武器に、${nextYear}年はさらに高みへ` : `${nextYear}年は自分の黄金タイムを味方につける`,
    nextYearThemeEn: topTask ? `Take "${topTask}" to the next level in ${nextYear}` : `Own your golden hours throughout ${nextYear}`,
    cardOneLinerJa: `${stats.totalPosts}回の勝利が刻んだ、揺るぎない進化。`,
    cardOneLinerEn: `${stats.totalPosts} victories forged into unstoppable momentum.`,
  };
}

/**
 * 1年分の生データから V-REWIND スナップショットを集計するメイン関数
 *
 * @param {Object} params
 * @param {string} params.uid
 * @param {number} params.year
 * @param {Object} params.userData
 * @param {Array<Object>} params.posts - ユーザーの投稿リスト（全期間または対象年）
 * @param {Array<Object>} params.sentNotifications - 自分が送信した通知（reactionReceived）
 * @param {Array<Object>} params.receivedNotifications - 自分が受信した通知（reactionReceived, rescueRevived, isTopRunner 等）
 * @param {Object<string, {displayName?: string, username?: string, photoUrl?: string}>} [params.friendProfiles]
 * @param {Date} [params.nowUtc]
 * @param {number} [params.tzOffsetMinutes]
 */
function aggregateYearlyReviewData({
  uid,
  year,
  userData = {},
  posts = [],
  sentNotifications = [],
  receivedNotifications = [],
  friendProfiles = {},
  nowUtc = new Date(),
  tzOffsetMinutes = DEFAULT_TZ_OFFSET_MINUTES,
}) {
  const { startUtc, endUtc } = getYearUtcBounds(year, tzOffsetMinutes);
  const finalized = isYearFinalized(year, nowUtc, tzOffsetMinutes);

  // 対象年の投稿のみを抽出し、作成日時昇順に並べる
  const yearPosts = [];
  for (const post of posts) {
    const createdAt = toDateSafe(post.createdAt);
    if (!createdAt) continue;
    if (createdAt.getTime() >= startUtc.getTime() && createdAt.getTime() <= endUtc.getTime()) {
      yearPosts.push({ ...post, _createdAtDate: createdAt });
    }
  }
  yearPosts.sort((a, b) => a._createdAtDate.getTime() - b._createdAtDate.getTime());

  const totalPosts = yearPosts.length;
  const mode = totalPosts === 0 ? "zero" : totalPosts < 10 ? "prologue" : "full";

  // ── 日付・月・曜日・時間帯・シークレット・ウェアラブル集計 ──
  const heatmapSet = new Set();
  const monthlyCounts = new Array(12).fill(0);
  const weekdayCounts = { 1: 0, 2: 0, 3: 0, 4: 0, 5: 0, 6: 0, 7: 0 };
  const timeRangeCounts = { morning: 0, afternoon: 0, evening: 0, lateNight: 0 };

  let secretPostsCount = 0;
  let publicPostsCount = 0;
  let wearablePostsCount = 0;
  let earlyMorningCount = 0; // 5:00-10:59
  let lateNightCount = 0;    // 21:00-4:59
  let earliestTimeMinutes = null;
  let earliestPostTime = null;
  let earliestPostDate = null;
  let latestNightScore = null;
  let latestNightTime = null;
  let latestNightDate = null;

  let totalVFireReceived = 0;
  let totalEmojiReceived = 0;

  // プライバシー保護：シークレット投稿はタスクランキング・写真選定・BGM集計から除外する
  const nonSecretPosts = [];
  const taskCounts = new Map();
  const h1TaskCounts = new Map();
  const h2TaskCounts = new Map();
  const categoryCounts = new Map();
  const bgmMap = new Map();
  const postsPerDay = new Map();
  const cheerEmojiCounts = new Map();

  for (const post of yearPosts) {
    const createdAt = post._createdAtDate;
    const local = shiftToLocalDate(createdAt, tzOffsetMinutes);
    const ymd = formatLocalYmd(createdAt, tzOffsetMinutes);
    heatmapSet.add(ymd);
    postsPerDay.set(ymd, (postsPerDay.get(ymd) || 0) + 1);

    const monthIdx = local.getUTCMonth(); // 0..11
    monthlyCounts[monthIdx] += 1;

    const jsDay = local.getUTCDay(); // 0=Sun..6=Sat
    const isoWeekday = jsDay === 0 ? 7 : jsDay; // 1=Mon..7=Sun
    weekdayCounts[isoWeekday] += 1;

    const hour = local.getUTCHours();
    const minute = local.getUTCMinutes();
    const timeRange = classifyTimeRange(hour);
    timeRangeCounts[timeRange] += 1;

    if (hour >= 5 && hour <= 10) earlyMorningCount += 1;
    if (hour >= 21 || hour <= 4) lateNightCount += 1;

    // 4:00以降の最も早い朝活時刻をトリビア候補として記録
    if (hour >= 4 && hour < 12) {
      const mins = hour * 60 + minute;
      if (earliestTimeMinutes === null || mins < earliestTimeMinutes) {
        earliestTimeMinutes = mins;
        earliestPostTime = formatLocalHm(createdAt, tzOffsetMinutes);
        earliestPostDate = ymd;
      }
    }

    // 22:00〜03:59 の最も夜更かしな勝利時刻をトリビア候補として記録
    if (hour >= 22 || hour < 4) {
      const nightScore = hour >= 22 ? (hour - 22) * 60 + minute : (hour + 2) * 60 + minute;
      if (latestNightScore === null || nightScore > latestNightScore) {
        latestNightScore = nightScore;
        latestNightTime = formatLocalHm(createdAt, tzOffsetMinutes);
        latestNightDate = ymd;
      }
    }

    if (post.isSecret === true) {
      secretPostsCount += 1;
    } else {
      nonSecretPosts.push(post);
      const tName = String(post.taskName || "").trim();
      if (tName.length > 0) {
        taskCounts.set(tName, (taskCounts.get(tName) || 0) + 1);
        if (monthIdx <= 5) {
          h1TaskCounts.set(tName, (h1TaskCounts.get(tName) || 0) + 1);
        } else {
          h2TaskCounts.set(tName, (h2TaskCounts.get(tName) || 0) + 1);
        }
      }
      const aiCat = post.aiCategory ? String(post.aiCategory).trim() : null;
      if (aiCat) {
        categoryCounts.set(aiCat, (categoryCounts.get(aiCat) || 0) + 1);
      }
      if (post.bgmTitle && post.bgmUrl) {
        const bgmKey = `${post.bgmTitle}__${post.bgmArtist || ""}`;
        const existing = bgmMap.get(bgmKey);
        if (existing) {
          existing.count += 1;
        } else {
          bgmMap.set(bgmKey, {
            title: String(post.bgmTitle),
            artist: String(post.bgmArtist || ""),
            previewUrl: String(post.bgmUrl),
            artworkUrl: post.bgmArtworkUrl ? String(post.bgmArtworkUrl) : null,
            count: 1,
          });
        }
      }
    }

    if (post.isPublic === true) publicPostsCount += 1;
    if (
      post.captureSource === "meta_glasses" ||
      post.captureSource === "apple_watch_vcard" ||
      post.captureSource === "shortcut"
    ) {
      wearablePostsCount += 1;
    }

    totalVFireReceived += Number(post.reactionCount) || 0;
    totalEmojiReceived += countEmojiReactions(post);

    // 仲間から届いた称賛絵文字（🔥以外）を集計
    if (post.userReactions && typeof post.userReactions === "object") {
      for (const emojiVal of Object.values(post.userReactions)) {
        if (typeof emojiVal === "string") {
          const trimmed = emojiVal.trim();
          if (trimmed.length > 0 && trimmed !== "🔥") {
            cheerEmojiCounts.set(trimmed, (cheerEmojiCounts.get(trimmed) || 0) + 1);
          }
        }
      }
    }
  }

  const heatmapDates = [...heatmapSet].sort();
  const activeDays = heatmapDates.length;
  const calculatedStreak = calculateLongestStreakFromDates(heatmapDates);
  const maxStreakInYear = calculatedStreak;
  const firstPostDate = heatmapDates.length > 0 ? heatmapDates[0] : null;

  // ピーク月
  let peakMonth = 0;
  let peakMonthCount = 0;
  for (let i = 0; i < 12; i++) {
    if (monthlyCounts[i] > peakMonthCount) {
      peakMonthCount = monthlyCounts[i];
      peakMonth = i + 1; // 1..12
    }
  }

  // 最もアクティブな曜日
  let mostActiveDayOfWeek = 0;
  let mostActiveDayCount = 0;
  for (let d = 1; d <= 7; d++) {
    if (weekdayCounts[d] > mostActiveDayCount) {
      mostActiveDayCount = weekdayCounts[d];
      mostActiveDayOfWeek = d;
    }
  }

  // ゴールデンタイム
  let goldenTimeRange = null;
  let maxTimeCount = 0;
  for (const [range, cnt] of Object.entries(timeRangeCounts)) {
    if (cnt > maxTimeCount) {
      maxTimeCount = cnt;
      goldenTimeRange = range;
    }
  }

  // TOP 3 タスク
  const nonSecretTotal = nonSecretPosts.length || 1;
  const topTasks = [...taskCounts.entries()]
    .sort((a, b) => b[1] - a[1])
    .slice(0, 3)
    .map(([name, count]) => ({
      name,
      count,
      sharePercent: Math.round((count / nonSecretTotal) * 100),
    }));

  // AIカテゴリ構成比
  const categorizedTotal = [...categoryCounts.values()].reduce((acc, v) => acc + v, 0) || 1;
  const categoryBreakdown = [...categoryCounts.entries()]
    .sort((a, b) => b[1] - a[1])
    .slice(0, 5)
    .map(([category, count]) => ({
      category,
      count,
      sharePercent: Math.round((count / categorizedTotal) * 100),
    }));

  // TOP BGM（使用回数順に最大8曲。同じプレビューURLの重複を排除）
  const topBgmList = [...bgmMap.values()].sort((a, b) => b.count - a.count);
  const topBgms = [];
  const seenPreviewUrls = new Set();
  for (const track of topBgmList) {
    if (!track.previewUrl || seenPreviewUrls.has(track.previewUrl)) continue;
    seenPreviewUrls.add(track.previewUrl);
    topBgms.push(track);
    if (topBgms.length >= MAX_TOP_BGMS) break;
  }
  const topBgm = topBgms.length > 0 ? topBgms[0] : null;

  // ── 代表写真選出（isSecret は完全除外）──
  const publicImagePosts = nonSecretPosts.filter(
    (p) => (typeof p.imageUrl === "string" && p.imageUrl.length > 0) ||
      (typeof p.thumbnailUrl === "string" && p.thumbnailUrl.length > 0)
  );

  // Before → After（最多タスクで2枚以上あればその最初と最新を優先、なければ全体から）
  let originPostRaw = null;
  let latestPostRaw = null;
  if (publicImagePosts.length >= 2) {
    const topTaskName = topTasks.length > 0 ? topTasks[0].name : null;
    const sameTaskPhotos = topTaskName
      ? publicImagePosts.filter((p) => String(p.taskName || "").trim() === topTaskName)
      : [];
    if (sameTaskPhotos.length >= 2) {
      originPostRaw = sameTaskPhotos[0];
      latestPostRaw = sameTaskPhotos[sameTaskPhotos.length - 1];
    } else {
      originPostRaw = publicImagePosts[0];
      latestPostRaw = publicImagePosts[publicImagePosts.length - 1];
    }
  } else if (publicImagePosts.length === 1) {
    originPostRaw = publicImagePosts[0];
  }

  let evolutionDays = 0;
  if (originPostRaw && latestPostRaw) {
    const diffMs = latestPostRaw._createdAtDate.getTime() - originPostRaw._createdAtDate.getTime();
    evolutionDays = Math.max(0, Math.round(diffMs / (24 * 60 * 60 * 1000)));
  }

  // 殿堂入り1枚（リアクション＋絵文字スコア最高、写真あり優先）
  let legendPostRaw = null;
  let legendScore = -1;
  for (const post of publicImagePosts) {
    const score = (Number(post.reactionCount) || 0) + countEmojiReactions(post) * 3;
    if (score > legendScore) {
      legendScore = score;
      legendPostRaw = post;
    }
  }
  // 反応が0件でも写真があれば最新以外（または最初）を置かず、反応1件以上のときだけ殿堂入りにする
  if (legendScore <= 0) {
    legendPostRaw = null;
  }

  const mosaicImageUrls = selectMosaicImages(publicImagePosts, tzOffsetMinutes);
  const flashbackPhotos = selectFlashbackPhotos(publicImagePosts, tzOffsetMinutes);

  // 前半（1〜6月）→ 後半（7〜12月）の主力タスク進化ストーリー
  const topH1 = [...h1TaskCounts.entries()].sort((a, b) => b[1] - a[1])[0] || null;
  const topH2 = [...h2TaskCounts.entries()].sort((a, b) => b[1] - a[1])[0] || null;
  const halfYearShift =
    topH1 && topH2
      ? {
          firstHalfTask: topH1[0],
          firstHalfCount: topH1[1],
          secondHalfTask: topH2[0],
          secondHalfCount: topH2[1],
          evolved: topH1[0] !== topH2[0],
        }
      : null;

  // 仲間から届いた称賛絵文字 TOP 3
  const topCheerEmojis = [...cheerEmojiCounts.entries()]
    .sort((a, b) => b[1] - a[1])
    .slice(0, 3)
    .map(([emoji, count]) => ({ emoji, count }));

  // 非シークレット投稿の印象的なキャプション抜粋（最大3件・AI総評用）
  const captionCandidates = [originPostRaw, legendPostRaw, latestPostRaw, ...nonSecretPosts];
  const memorableCaptions = [];
  const seenCaptions = new Set();
  for (const post of captionCandidates) {
    if (!post || post.isSecret === true || !post.caption) continue;
    const text = String(post.caption).trim();
    if (text.length < 3 || seenCaptions.has(text)) continue;
    seenCaptions.add(text);
    memorableCaptions.push(text.length > 60 ? `${text.slice(0, 59)}…` : text);
    if (memorableCaptions.length >= 3) break;
  }

  // 1日最多タスク達成日（2回以上の日のみ対象）
  let mostUnstoppableDayYmd = null;
  let mostUnstoppableDayCount = 0;
  for (const [ymd, cnt] of postsPerDay.entries()) {
    if (cnt > mostUnstoppableDayCount) {
      mostUnstoppableDayCount = cnt;
      mostUnstoppableDayYmd = ymd;
    }
  }

  // ── 通知ベースの仲間との絆・救済・トップランナー集計 ──
  const sentByUid = new Map();
  let totalVFireSent = 0;
  for (const n of sentNotifications) {
    const createdAt = toDateSafe(n.createdAt);
    if (!createdAt || createdAt < startUtc || createdAt > endUtc) continue;
    if (n.type !== "reactionReceived") continue;
    if (n.emoji) continue; // 絵文字ではなくVFIREを集計
    const toUid = n.toUid ? String(n.toUid) : null;
    const count = Number(n.reactionCount) || 0;
    if (toUid && toUid !== uid && count > 0) {
      totalVFireSent += count;
      sentByUid.set(toUid, (sentByUid.get(toUid) || 0) + count);
    }
  }

  const receivedByUid = new Map();
  let rescueRevivedCount = 0;
  let helpedRescueCount = 0;
  let topRunnerCount = 0;
  const seenRevivalPostIds = new Set();

  for (const n of receivedNotifications) {
    const createdAt = toDateSafe(n.createdAt);
    if (!createdAt || createdAt < startUtc || createdAt > endUtc) continue;

    if (n.isTopRunner === true) {
      topRunnerCount += 1;
    }

    if (n.type === "rescueRevived") {
      const key = String(n.relatedId || n.id || "");
      if (n.fromUid === uid && n.toUid === uid) {
        if (!seenRevivalPostIds.has(`self_${key}`)) {
          seenRevivalPostIds.add(`self_${key}`);
          rescueRevivedCount += 1;
        }
      } else if (n.toUid === uid && n.fromUid && n.fromUid !== uid) {
        if (!seenRevivalPostIds.has(`help_${key}`)) {
          seenRevivalPostIds.add(`help_${key}`);
          helpedRescueCount += 1;
        }
      }
      continue;
    }

    if (n.type === "reactionReceived" && !n.emoji) {
      const fromUid = n.fromUid ? String(n.fromUid) : null;
      const count = Number(n.reactionCount) || 0;
      if (fromUid && fromUid !== uid && count > 0) {
        receivedByUid.set(fromUid, (receivedByUid.get(fromUid) || 0) + count);
      }
    }
  }

  const pickTopFriend = (map) => {
    let bestUid = null;
    let bestCount = 0;
    for (const [fUid, cnt] of map.entries()) {
      if (cnt > bestCount) {
        bestCount = cnt;
        bestUid = fUid;
      }
    }
    if (!bestUid || bestCount <= 0) return null;
    const prof = friendProfiles[bestUid] || {};
    return {
      uid: bestUid,
      name: prof.displayName || prof.username || "フレンド",
      photoUrl: prof.photoUrl || null,
      count: bestCount,
    };
  };

  const biggestSupporter = pickTopFriend(receivedByUid);
  const topCheeree = pickTopFriend(sentByUid);

  // ── パーソナル・トリビア選出（旧単一フィールド互換＋複数配列 triviaItems）──
  const triviaItems = [];
  if (earliestPostTime && earliestTimeMinutes !== null && earliestTimeMinutes <= 9 * 60) {
    triviaItems.push({
      type: "earliest_morning",
      value: earliestPostTime,
      meta: earliestPostDate,
    });
  }
  if (mostUnstoppableDayCount >= 2 && mostUnstoppableDayYmd) {
    triviaItems.push({
      type: "most_unstoppable_day",
      value: String(mostUnstoppableDayCount),
      meta: mostUnstoppableDayYmd,
    });
  }
  if (latestNightTime && latestNightDate) {
    triviaItems.push({
      type: "latest_night",
      value: latestNightTime,
      meta: latestNightDate,
    });
  }
  if (topRunnerCount >= 2) {
    triviaItems.push({
      type: "top_runner",
      value: String(topRunnerCount),
      meta: null,
    });
  }
  if (wearablePostsCount >= 1) {
    triviaItems.push({
      type: "wearable_instant",
      value: String(wearablePostsCount),
      meta: null,
    });
  }
  if (publicPostsCount >= 5) {
    triviaItems.push({
      type: "global_sharer",
      value: String(publicPostsCount),
      meta: null,
    });
  }
  const ownedBadgesCount = Array.isArray(userData.ownedBadges) ? userData.ownedBadges.length : 0;
  const seasonCount = Array.isArray(userData.processedSeasonTaskIds)
    ? userData.processedSeasonTaskIds.length
    : 0;
  const badgeOrSeasonTotal = Math.max(ownedBadgesCount, seasonCount);
  if (badgeOrSeasonTotal >= 1) {
    triviaItems.push({
      type: "season_badges",
      value: String(badgeOrSeasonTotal),
      meta: null,
    });
  }
  if (triviaItems.length === 0 && earliestPostTime) {
    triviaItems.push({
      type: "earliest_morning",
      value: earliestPostTime,
      meta: earliestPostDate,
    });
  }
  const finalTriviaItems = triviaItems.slice(0, 4);

  // 旧バージョン（v2）クライアント向け単一トリビアフィールド（後方互換維持）
  let triviaType = null;
  let triviaValue = null;
  let triviaMeta = null;
  if (earliestPostTime && earliestTimeMinutes !== null && earliestTimeMinutes <= 8 * 60) {
    triviaType = "earliest_morning";
    triviaValue = earliestPostTime;
    triviaMeta = earliestPostDate;
  } else if (topRunnerCount >= 2) {
    triviaType = "top_runner";
    triviaValue = String(topRunnerCount);
  } else if (wearablePostsCount >= 1) {
    triviaType = "wearable_instant";
    triviaValue = String(wearablePostsCount);
  } else if (publicPostsCount >= 5) {
    triviaType = "global_sharer";
    triviaValue = String(publicPostsCount);
  } else if (earliestPostTime) {
    triviaType = "earliest_morning";
    triviaValue = earliestPostTime;
    triviaMeta = earliestPostDate;
  }

  const rarityTier = determineRarityTier({ totalPosts, maxStreakInYear });
  const asOfDateYmd = finalized ? `${year}-12-31` : formatLocalYmd(nowUtc, tzOffsetMinutes);

  const baseStats = {
    schemaVersion: YEARLY_REVIEW_SCHEMA_VERSION,
    year,
    uid,
    username: userData.displayName || userData.username || "",
    userHandle: userData.userId || userData.username || "",
    mode,
    isFinalized: finalized,
    asOfDateYmd,
    rarityTier,
    totalPosts,
    secretPostsCount,
    publicPostsCount,
    wearablePostsCount,
    activeDays,
    maxStreakInYear,
    allTimeMaxStreak: Math.max(Number(userData.maxStreak) || 0, maxStreakInYear),
    firstPostDate,
    heatmapDates,
    monthlyCounts,
    peakMonth,
    peakMonthCount,
    mostActiveDayOfWeek,
    mostActiveDayCount,
    goldenTimeRange,
    earlyMorningRatio: totalPosts > 0 ? earlyMorningCount / totalPosts : 0,
    lateNightRatio: totalPosts > 0 ? lateNightCount / totalPosts : 0,
    triviaType,
    triviaValue,
    triviaMeta,
    triviaItems: finalTriviaItems,
    topTasks,
    halfYearShift,
    categoryBreakdown,
    originPost: buildHighlightPostSnapshot(originPostRaw, tzOffsetMinutes),
    latestPost: buildHighlightPostSnapshot(latestPostRaw, tzOffsetMinutes),
    evolutionDays,
    legendPost: buildHighlightPostSnapshot(legendPostRaw, tzOffsetMinutes),
    mosaicImageUrls,
    flashbackPhotos,
    memorableCaptions,
    topBgm,
    topBgms,
    totalVFireReceived,
    totalEmojiReceived,
    topCheerEmojis,
    totalVFireSent,
    biggestSupporter,
    topCheeree,
    rescueRevivedCount,
    helpedRescueCount,
    topRunnerCount,
  };

  const archetype = determineArchetype(baseStats);
  const fallbackNarrative = buildFallbackNarrative(baseStats, archetype);

  return {
    ...baseStats,
    archetype,
    aiNarrativeJa: fallbackNarrative.narrativeJa,
    aiNarrativeEn: fallbackNarrative.narrativeEn,
    aiNextYearThemeJa: fallbackNarrative.nextYearThemeJa,
    aiNextYearThemeEn: fallbackNarrative.nextYearThemeEn,
    cardOneLinerJa: fallbackNarrative.cardOneLinerJa,
    cardOneLinerEn: fallbackNarrative.cardOneLinerEn,
    isAiGenerated: false,
  };
}

module.exports = {
  DEFAULT_TZ_OFFSET_MINUTES,
  YEARLY_REVIEW_SCHEMA_VERSION,
  toDateSafe,
  formatLocalYmd,
  formatLocalHm,
  getYearUtcBounds,
  isYearFinalized,
  calculateLongestStreakFromDates,
  selectFlashbackPhotos,
  determineRarityTier,
  determineArchetype,
  buildFallbackNarrative,
  aggregateYearlyReviewData,
};
