const assert = require("assert");
const {
  calculateLongestStreakFromDates,
  isYearFinalized,
  determineRarityTier,
  determineArchetype,
  aggregateYearlyReviewData,
} = require("./yearly_review_helper");

let passed = 0;
let failed = 0;

function test(name, fn) {
  try {
    fn();
    console.log(`✅ PASS: ${name}`);
    passed++;
  } catch (e) {
    console.error(`❌ FAIL: ${name}`);
    console.error(e);
    failed++;
  }
}

test("最長連続日数をYYYY-MM-DD配列から正確に計算できる", () => {
  const dates = [
    "2026-01-01",
    "2026-01-02",
    "2026-01-03",
    "2026-01-10",
    "2026-01-11",
    "2026-01-12",
    "2026-01-13",
    "2026-01-14",
  ];
  assert.strictEqual(calculateLongestStreakFromDates(dates), 5);
  assert.strictEqual(calculateLongestStreakFromDates([]), 0);
});

test("年の確定判定（JST基準で12/31 23:59まではfalse、1/1 0:00以降はtrue）", () => {
  // 2026-12-31 23:59:00 JST = 2026-12-31 14:59:00 UTC
  assert.strictEqual(isYearFinalized(2026, new Date("2026-12-31T14:59:00Z"), 540), false);
  // 2027-01-01 00:00:01 JST = 2026-12-31 15:00:01 UTC
  assert.strictEqual(isYearFinalized(2026, new Date("2026-12-31T15:00:01Z"), 540), true);
});

test("投稿0件時は mode='zero' かつ SPARK IGNITER に安全にフォールバックする", () => {
  const res = aggregateYearlyReviewData({
    uid: "u1",
    year: 2026,
    userData: { displayName: "Renn" },
    posts: [],
    nowUtc: new Date("2026-12-23T06:00:00Z"),
  });
  assert.strictEqual(res.mode, "zero");
  assert.strictEqual(res.totalPosts, 0);
  assert.strictEqual(res.archetype.id, "spark_igniter");
  assert.strictEqual(res.isFinalized, false);
});

test("投稿1〜9件は mode='prologue' になりシークレット投稿の写真とタスク名が完全に除外される", () => {
  const posts = [
    {
      id: "p1",
      userId: "u1",
      taskName: "秘密の日記",
      imageUrl: "https://example.com/secret.jpg",
      isSecret: true,
      reactionCount: 999,
      createdAt: new Date("2026-02-01T01:00:00Z"), // 10:00 JST
    },
    {
      id: "p2",
      userId: "u1",
      taskName: "朝ラン",
      imageUrl: "https://example.com/run1.jpg",
      isSecret: false,
      reactionCount: 20,
      aiCategory: "ワークアウト",
      createdAt: new Date("2026-03-01T21:30:00Z"), // 2026-03-02 06:30 JST
    },
    {
      id: "p3",
      userId: "u1",
      taskName: "朝ラン",
      imageUrl: "https://example.com/run2.jpg",
      isSecret: false,
      reactionCount: 55,
      aiCategory: "ワークアウト",
      bgmTitle: "Lose Yourself",
      bgmArtist: "Eminem",
      bgmUrl: "https://example.com/preview.m4a",
      createdAt: new Date("2026-11-10T22:00:00Z"), // 2026-11-11 07:00 JST
    },
  ];

  const res = aggregateYearlyReviewData({
    uid: "u1",
    year: 2026,
    userData: { displayName: "Renn", maxStreak: 12 },
    posts,
    nowUtc: new Date("2026-12-23T06:00:00Z"),
  });

  assert.strictEqual(res.mode, "prologue");
  assert.strictEqual(res.totalPosts, 3);
  assert.strictEqual(res.secretPostsCount, 1);
  assert.strictEqual(res.activeDays, 3);
  // シークレットタスク・写真は一切露出しない
  assert.strictEqual(res.topTasks.length, 1);
  assert.strictEqual(res.topTasks[0].name, "朝ラン");
  assert.strictEqual(res.originPost.postId, "p2");
  assert.strictEqual(res.latestPost.postId, "p3");
  assert.strictEqual(res.legendPost.postId, "p3");
  assert.strictEqual(res.mosaicImageUrls.includes("https://example.com/secret.jpg"), false);
  assert.strictEqual(res.topBgm.title, "Lose Yourself");
  assert.strictEqual(res.topBgms.length, 1);
  assert.strictEqual(res.legendPost.bgmUrl, "https://example.com/preview.m4a");
  assert.strictEqual(res.schemaVersion, 3);
  assert.strictEqual(res.rarityTier, "ignited");
  assert.strictEqual(res.flashbackPhotos.length, 2);
  assert.strictEqual(
    res.flashbackPhotos.some((p) => p.imageUrl.includes("secret.jpg")),
    false
  );
  assert.strictEqual(res.asOfDateYmd, "2026-12-23");
});

test("10件以上のフル集計：仲間との絆・救済復活・アーキタイプ判定（IRON PHOENIX）が正確に機能する", () => {
  const posts = [];
  for (let i = 1; i <= 12; i++) {
    posts.push({
      id: `p_${i}`,
      userId: "u1",
      taskName: i <= 8 ? "筋トレ" : "英語",
      aiCategory: i <= 8 ? "ワークアウト" : "学習",
      imageUrl: `https://example.com/${i}.jpg`,
      isSecret: false,
      reactionCount: i * 10,
      userReactions: i === 12 ? { u2: "👏", u3: "👑" } : {},
      createdAt: new Date(Date.UTC(2026, 9, i, 0, 0, 0)), // 2026年10月1日〜12日 09:00 JST
    });
  }
  // 2025年の投稿（除外されるべき）
  posts.push({
    id: "old_2025",
    userId: "u1",
    taskName: "去年のタスク",
    imageUrl: "https://example.com/old.jpg",
    createdAt: new Date("2025-12-30T00:00:00Z"),
  });

  const sentNotifications = [
    { type: "reactionReceived", fromUid: "u1", toUid: "u2", reactionCount: 80, createdAt: new Date("2026-10-05T00:00:00Z") },
    { type: "reactionReceived", fromUid: "u1", toUid: "u3", reactionCount: 25, createdAt: new Date("2026-10-06T00:00:00Z") },
  ];
  const receivedNotifications = [
    { type: "reactionReceived", fromUid: "u3", toUid: "u1", reactionCount: 140, createdAt: new Date("2026-10-07T00:00:00Z") },
    { type: "rescueRevived", fromUid: "u1", toUid: "u1", relatedId: "p_5", createdAt: new Date("2026-10-05T12:00:00Z") },
    { type: "rescueRevived", fromUid: "u2", toUid: "u1", relatedId: "other_post", createdAt: new Date("2026-10-08T12:00:00Z") },
  ];

  const res = aggregateYearlyReviewData({
    uid: "u1",
    year: 2026,
    userData: { displayName: "Renn" },
    posts,
    sentNotifications,
    receivedNotifications,
    friendProfiles: {
      u2: { displayName: "Yusuke", photoUrl: "https://example.com/y.jpg" },
      u3: { displayName: "Ken", photoUrl: "https://example.com/k.jpg" },
    },
    nowUtc: new Date("2027-01-02T00:00:00Z"),
  });

  assert.strictEqual(res.mode, "full");
  assert.strictEqual(res.isFinalized, true);
  assert.strictEqual(res.totalPosts, 12);
  assert.strictEqual(res.maxStreakInYear, 12);
  assert.strictEqual(res.peakMonth, 10);
  assert.strictEqual(res.biggestSupporter.uid, "u3");
  assert.strictEqual(res.biggestSupporter.name, "Ken");
  assert.strictEqual(res.topCheeree.uid, "u2");
  assert.strictEqual(res.topCheeree.name, "Yusuke");
  assert.strictEqual(res.rescueRevivedCount, 1);
  assert.strictEqual(res.helpedRescueCount, 1);
  assert.strictEqual(res.archetype.id, "iron_phoenix");
  assert.strictEqual(res.legendPost.postId, "p_12");
});

test("朝型アーキタイプ（DAWNBREAKER）の判定", () => {
  const arch = determineArchetype({
    totalPosts: 20,
    rescueRevivedCount: 0,
    maxStreakInYear: 10,
    helpedRescueCount: 0,
    totalVFireSent: 50,
    totalVFireReceived: 100,
    earlyMorningRatio: 0.65,
    lateNightRatio: 0.1,
    secretPostsCount: 0,
    topTasks: [{ name: "朝ヨガ", sharePercent: 50 }],
    categoryBreakdown: [{ category: "生活習慣", sharePercent: 50 }],
    goldenTimeRange: "morning",
  });
  assert.strictEqual(arch.id, "dawnbreaker");
});

test("v3新機能：flashbackPhotos時系列ソート・称賛絵文字TOP3・前半後半進化・レアリティ等級・深夜＆1日最多トリビア", () => {
  const posts = [
    {
      id: "h1_1",
      userId: "u1",
      taskName: "読書",
      caption: "今年最初の1冊を読破！",
      imageUrl: "https://example.com/jan.jpg",
      isSecret: false,
      reactionCount: 15,
      userReactions: { f1: "👏", f2: "🔥", f3: "👏" },
      createdAt: new Date("2026-01-15T15:30:00Z"), // 2026-01-16 00:30 JST (深夜)
    },
    {
      id: "h1_secret",
      userId: "u1",
      taskName: "シークレット目標",
      caption: "絶対に秘密のメモ",
      imageUrl: "https://example.com/secret2.jpg",
      isSecret: true,
      reactionCount: 99,
      createdAt: new Date("2026-02-01T00:00:00Z"),
    },
    {
      id: "h2_1",
      userId: "u1",
      taskName: "筋トレ",
      caption: "ベンチプレス自己ベスト更新",
      imageUrl: "https://example.com/oct1.jpg",
      isSecret: false,
      reactionCount: 40,
      userReactions: { f1: "💪", f2: "👑", f3: "👏" },
      createdAt: new Date("2026-10-10T01:00:00Z"), // 2026-10-10 10:00 JST
    },
    {
      id: "h2_2",
      userId: "u1",
      taskName: "筋トレ",
      caption: "同日2回目の勝利！",
      imageUrl: "https://example.com/oct2.jpg",
      isSecret: false,
      reactionCount: 30,
      userReactions: { f1: "💪" },
      createdAt: new Date("2026-10-10T08:00:00Z"), // 2026-10-10 17:00 JST（同日2回目）
    },
  ];

  const res = aggregateYearlyReviewData({
    uid: "u1",
    year: 2026,
    userData: { displayName: "Renn", ownedBadges: ["winter_arc_2026"] },
    posts,
    nowUtc: new Date("2026-12-27T08:00:00Z"),
  });

  // flashbackPhotos: シークレット除外＆時系列昇順
  assert.strictEqual(res.flashbackPhotos.length, 3);
  assert.strictEqual(res.flashbackPhotos[0].postId, "h1_1");
  assert.strictEqual(res.flashbackPhotos[2].postId, "h2_2");

  // 称賛絵文字TOP3（🔥は除外、👏が3回で1位、💪が2回で2位）
  assert.strictEqual(res.topCheerEmojis[0].emoji, "👏");
  assert.strictEqual(res.topCheerEmojis[0].count, 3);
  assert.strictEqual(res.topCheerEmojis[1].emoji, "💪");
  assert.strictEqual(res.topCheerEmojis[1].count, 2);

  // 前半→後半の進化（読書 → 筋トレ）
  assert.ok(res.halfYearShift);
  assert.strictEqual(res.halfYearShift.firstHalfTask, "読書");
  assert.strictEqual(res.halfYearShift.secondHalfTask, "筋トレ");
  assert.strictEqual(res.halfYearShift.evolved, true);

  // 秘密のキャプションが memorableCaptions に混入しないこと
  assert.strictEqual(
    res.memorableCaptions.some((c) => c.includes("秘密")),
    false
  );

  // 複数トリビア（1日最多2回・深夜00:30・シーズンバッジ）
  const types = res.triviaItems.map((t) => t.type);
  assert.ok(types.includes("most_unstoppable_day"));
  assert.ok(types.includes("latest_night"));
  assert.ok(types.includes("season_badges"));

  // レアリティ等級境界値テスト
  assert.strictEqual(determineRarityTier({ totalPosts: 5, maxStreakInYear: 3 }), "ignited");
  assert.strictEqual(determineRarityTier({ totalPosts: 25, maxStreakInYear: 7 }), "gold");
  assert.strictEqual(determineRarityTier({ totalPosts: 60, maxStreakInYear: 10 }), "platinum");
  assert.strictEqual(determineRarityTier({ totalPosts: 15, maxStreakInYear: 14 }), "platinum");
  assert.strictEqual(determineRarityTier({ totalPosts: 150, maxStreakInYear: 5 }), "mythic");
  assert.strictEqual(determineRarityTier({ totalPosts: 35, maxStreakInYear: 30 }), "mythic");
});

console.log(`\nYearly Review Logic Tests: ${passed} passed, ${failed} failed.`);
if (failed > 0) process.exit(1);
