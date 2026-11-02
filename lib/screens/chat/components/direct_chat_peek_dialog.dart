import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:intl/intl.dart';
import '../../../config/app_colors.dart';
import '../../../config/routes.dart';
import '../../../l10n/app_localizations.dart';
import '../../../models/direct_chat.dart';
import '../../../providers/direct_chat_provider.dart';
import '../../../providers/service_providers.dart';

/// LINE風の長押しトーク覗き見プレビュー（Peek & Pop）ダイアログ
/// 
/// 【特徴】
/// 1. 既読がつかない: チャット画面へ正式入室するまで markAsRead を呼ばない
/// 2. 0秒表示: 直近メッセージを読み込みつつ、キャッシュ（lastMessage）を即時描画
/// 3. クイック応援: プレビュー画面から1タップで「ナイス！🔥」「お疲れ様！👏」を即座に送信可能
/// 4. ポップ操作: プレビューカード自体をタップするとそのままチャット画面へ遷移
class DirectChatPeekDialog extends ConsumerStatefulWidget {
  final DirectChatRoom room;
  final DirectChatParticipant otherParticipant;
  final VoidCallback onOpenChat;

  const DirectChatPeekDialog({
    super.key,
    required this.room,
    required this.otherParticipant,
    required this.onOpenChat,
  });

  /// 外部から簡単に呼び出すための静的ヘルパーメソッド
  static Future<void> show({
    required BuildContext context,
    required DirectChatRoom room,
    required DirectChatParticipant otherParticipant,
    required VoidCallback onOpenChat,
  }) async {
    // 長押し検知の触覚フィードバック（指先にポンッと伝わる演出）
    HapticFeedback.mediumImpact();

    await showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Dismiss Direct Chat Peek',
      barrierColor: Colors.black.withValues(alpha: 0.65),
      transitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (dialogContext, animation, secondaryAnimation) {
        return DirectChatPeekDialog(
          room: room,
          otherParticipant: otherParticipant,
          onOpenChat: onOpenChat,
        );
      },
      transitionBuilder: (context, animation, secondaryAnimation, child) {
        // バネのような弾性（Curves.easeOutBack）を持たせたスケールアップアニメーション
        final curvedAnimation = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutBack,
        );

        return BackdropFilter(
          filter: ImageFilter.blur(
            sigmaX: 14 * animation.value,
            sigmaY: 14 * animation.value,
          ),
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.88, end: 1.0).animate(curvedAnimation),
            child: FadeTransition(
              opacity: animation,
              child: child,
            ),
          ),
        );
      },
    );
  }

  @override
  ConsumerState<DirectChatPeekDialog> createState() => _DirectChatPeekDialogState();
}

class _DirectChatPeekDialogState extends ConsumerState<DirectChatPeekDialog> {
  bool _isSendingCheer = false;

  /// プレビュー画面からワンタップで相手に応援メッセージを送信する処理
  Future<void> _sendQuickCheer(String cheerText) async {
    if (_isSendingCheer) return;
    setState(() => _isSendingCheer = true);

    try {
      HapticFeedback.lightImpact();
      final currentUid = ref.read(currentAuthUidProvider);
      if (currentUid == null || currentUid.isEmpty) return;

      final myUser = ref.read(currentUserStreamProvider).valueOrNull;
      final myName = myUser?.displayName?.isNotEmpty == true
          ? myUser!.displayName!
          : (myUser?.username?.isNotEmpty == true ? myUser!.username! : 'User');

      await ref.read(directChatServiceProvider).sendMessage(
            chatId: widget.room.id,
            senderId: currentUid,
            otherUid: widget.otherParticipant.uid,
            text: cheerText,
            senderInfo: DirectChatParticipant(
              uid: currentUid,
              name: myName,
              photoUrl: myUser?.photoUrl,
            ),
            receiverInfo: widget.otherParticipant,
          );

      if (!mounted) return;
      final l10n = AppLocalizations.of(context)!;
      Navigator.of(context).pop();

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(Icons.check_circle_rounded, color: Colors.black, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  l10n.directChatPeekCheerSent,
                  style: const TextStyle(
                    color: Colors.black,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          backgroundColor: AppColors.accentGold,
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          duration: const Duration(seconds: 2),
        ),
      );
    } catch (e) {
      debugPrint('DirectChatPeekDialog quick cheer error: $e');
      if (mounted) {
        setState(() => _isSendingCheer = false);
      }
    }
  }

  /// 開かずに既読をつける処理
  Future<void> _markAsRead() async {
    final currentUid = ref.read(currentAuthUidProvider);
    if (currentUid == null || currentUid.isEmpty) return;

    HapticFeedback.lightImpact();
    await ref.read(directChatServiceProvider).markAsRead(
          chatId: widget.room.id,
          currentUid: currentUid,
        );

    if (mounted) {
      Navigator.of(context).pop();
    }
  }

  /// 相手のプロフィール画面を開く
  void _openProfile() {
    HapticFeedback.lightImpact();
    Navigator.of(context).pop();
    Navigator.pushNamed(
      context,
      AppRoutes.userProfile,
      arguments: widget.otherParticipant.uid,
    );
  }

  /// チャット画面を正式に開く（既読がつくPop遷移）
  void _openChatRoom() {
    HapticFeedback.lightImpact();
    Navigator.of(context).pop();
    widget.onOpenChat();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final currentUid = ref.watch(currentAuthUidProvider) ?? '';
    final messagesAsync = ref.watch(directChatMessagesStreamProvider(widget.room.id));
    final unreadCount = widget.room.getUnreadCount(currentUid);

    // 画面サイズに応じたレスポンシブな最大幅（タブレット等での横伸びを防止）
    final screenWidth = MediaQuery.of(context).size.width;
    final dialogWidth = screenWidth > 420 ? 380.0 : (screenWidth * 0.88);

    // クイック応援のプリセット文言
    final quickCheers = [
      l10n.directChatCheerNiceFight, // ナイスファイト！🔥
      l10n.directChatCheerInspired,  // さすが！刺激もらった👏
      l10n.directChatCheerAlwaysSupporting, // いつも応援してるよ！💪
      l10n.directChatCheerLookingGood, // 今日も最高にかっこいい✨
    ];

    return Center(
      child: Material(
        color: Colors.transparent,
        child: Container(
          width: dialogWidth,
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
          child: SingleChildScrollView(
            physics: const BouncingScrollPhysics(),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // ── 1. メイン：トークプレビューカード ──
                InkWell(
                  onTap: _openChatRoom,
                  borderRadius: BorderRadius.circular(20),
                  splashColor: AppColors.accentGold.withValues(alpha: 0.1),
                  child: Container(
                    decoration: BoxDecoration(
                      color: AppColors.isDark ? AppColors.bgElevated : AppColors.pureWhite,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: AppColors.isDark ? AppColors.grey20 : AppColors.grey85,
                        width: 1,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: AppColors.isDark ? 0.45 : 0.15),
                          blurRadius: 28,
                          offset: const Offset(0, 12),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // カードヘッダー（相手のアイコン・名前・安心の未読保持バッジ）
                        _buildHeader(context, l10n, unreadCount),

                        Divider(
                          height: 1,
                          color: AppColors.isDark ? AppColors.grey15 : AppColors.grey85,
                        ),

                        // メッセージプレビューリスト（最新が下に来る吹き出し形式）
                        _buildMessageBody(context, messagesAsync, currentUid),

                        Divider(
                          height: 1,
                          color: AppColors.isDark ? AppColors.grey15 : AppColors.grey85,
                        ),

                        // カード最下部の誘導フッター（タップで開くヒント）
                        _buildFooterHint(context, l10n),
                      ],
                    ),
                  ),
                ),

                const SizedBox(height: 10),

                // ── 2. V EFFECT特化：ワンタップ応援スロット ──
                _buildQuickCheerSection(context, l10n, quickCheers),

                const SizedBox(height: 8),

                // ── 3. クイックアクションメニューカード ──
                _buildActionMenu(context, l10n, unreadCount),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// プレビューカードのヘッダー部分
  Widget _buildHeader(BuildContext context, AppLocalizations l10n, int unreadCount) {
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      child: Row(
        children: [
          // 相手のアバターアイコン
          CircleAvatar(
            radius: 20,
            backgroundColor: AppColors.grey20,
            backgroundImage: widget.otherParticipant.photoUrl != null
                ? CachedNetworkImageProvider(widget.otherParticipant.photoUrl!)
                : null,
            child: widget.otherParticipant.photoUrl == null
                ? Text(
                    widget.otherParticipant.name.isNotEmpty
                        ? widget.otherParticipant.name[0].toUpperCase()
                        : '?',
                    style: TextStyle(
                      color: AppColors.pureWhite,
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  )
                : null,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        widget.otherParticipant.name,
                        style: TextStyle(
                          color: AppColors.textPrimary,
                          fontWeight: FontWeight.bold,
                          fontSize: 15,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (unreadCount > 0) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                        decoration: BoxDecoration(
                          color: AppColors.accentGold,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '$unreadCount',
                          style: const TextStyle(
                            color: Colors.black,
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 2),
                // 既読がつかないことをユーザーに安心させるバッジ
                Row(
                  children: [
                    Icon(
                      Icons.visibility_off_outlined,
                      size: 11,
                      color: AppColors.accentGold,
                    ),
                    const SizedBox(width: 3),
                    Text(
                      l10n.directChatPeekTitle,
                      style: TextStyle(
                        color: AppColors.accentGold,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          // チャットへ入室するアイコン
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: AppColors.isDark ? AppColors.grey20 : AppColors.grey15,
              shape: BoxShape.circle,
            ),
            child: Icon(
              Icons.open_in_new_rounded,
              size: 15,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }

  /// メッセージプレビューエリア
  Widget _buildMessageBody(
    BuildContext context,
    AsyncValue<List<DirectChatMessage>> messagesAsync,
    String currentUid,
  ) {
    return SizedBox(
      height: 230,
      child: messagesAsync.when(
        data: (messages) {
          if (messages.isEmpty) {
            // Firestoreサブコレクションがまだ空の場合、ルームの lastMessage でフォールバック
            if (widget.room.lastMessage != null && widget.room.lastMessage!.text.isNotEmpty) {
              return _buildFallbackSingleMessage(widget.room.lastMessage!, currentUid);
            }
            return Center(
              child: Text(
                AppLocalizations.of(context)!.directChatEmptyTitle,
                style: TextStyle(
                  color: AppColors.textMuted,
                  fontSize: 13,
                ),
              ),
            );
          }

          // 最新順（descending）のメッセージを、チャット画面同様に下から積み上げる（reverse: true）
          final previewMessages = messages.take(12).toList();

          return ListView.builder(
            reverse: true,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            itemCount: previewMessages.length,
            physics: const BouncingScrollPhysics(),
            itemBuilder: (context, index) {
              final msg = previewMessages[index];
              final isMe = msg.senderId == currentUid;
              return _buildMessageBubble(msg, isMe);
            },
          );
        },
        loading: () {
          // ロード中も待ち時間ゼロで直近メッセージを表示（0秒表示の最適化）
          if (widget.room.lastMessage != null && widget.room.lastMessage!.text.isNotEmpty) {
            return _buildFallbackSingleMessage(widget.room.lastMessage!, currentUid);
          }
          return Center(
            child: CircularProgressIndicator(
              color: AppColors.accentGold,
              strokeWidth: 2,
            ),
          );
        },
        error: (_, __) {
          if (widget.room.lastMessage != null && widget.room.lastMessage!.text.isNotEmpty) {
            return _buildFallbackSingleMessage(widget.room.lastMessage!, currentUid);
          }
          return Center(
            child: Text(
              'Failed to load messages',
              style: TextStyle(color: AppColors.error, fontSize: 12),
            ),
          );
        },
      ),
    );
  }

  /// lastMessage による即時表示フォールバック（ロード待ちを感じさせない演出）
  Widget _buildFallbackSingleMessage(DirectChatLastMessage lastMsg, String currentUid) {
    final isMe = lastMsg.senderId == currentUid;
    return Align(
      alignment: Alignment.bottomCenter,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          mainAxisAlignment: isMe ? MainAxisAlignment.end : MainAxisAlignment.start,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (!isMe) ...[
              CircleAvatar(
                radius: 12,
                backgroundColor: AppColors.grey20,
                backgroundImage: widget.otherParticipant.photoUrl != null
                    ? CachedNetworkImageProvider(widget.otherParticipant.photoUrl!)
                    : null,
                child: widget.otherParticipant.photoUrl == null
                    ? Text(
                        widget.otherParticipant.name.isNotEmpty
                            ? widget.otherParticipant.name[0].toUpperCase()
                            : '?',
                        style: const TextStyle(color: Colors.white, fontSize: 9),
                      )
                    : null,
              ),
              const SizedBox(width: 6),
            ],
            Flexible(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: isMe
                      ? AppColors.accentGold
                      : (AppColors.isDark ? AppColors.grey15 : AppColors.grey10),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  lastMsg.text,
                  style: TextStyle(
                    color: isMe ? Colors.black : AppColors.textPrimary,
                    fontSize: 13.5,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// メッセージの吹き出しコンポーネント
  Widget _buildMessageBubble(DirectChatMessage msg, bool isMe) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: isMe ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          // 相手からのメッセージの場合は左側に小さなアイコンを添える
          if (!isMe) ...[
            CircleAvatar(
              radius: 12,
              backgroundColor: AppColors.grey20,
              backgroundImage: widget.otherParticipant.photoUrl != null
                  ? CachedNetworkImageProvider(widget.otherParticipant.photoUrl!)
                  : null,
              child: widget.otherParticipant.photoUrl == null
                  ? Text(
                      widget.otherParticipant.name.isNotEmpty
                          ? widget.otherParticipant.name[0].toUpperCase()
                          : '?',
                      style: const TextStyle(color: Colors.white, fontSize: 9),
                    )
                  : null,
            ),
            const SizedBox(width: 6),
          ],

          // 自分のメッセージの送信時刻（左側に配置）
          if (isMe) ...[
            Text(
              DateFormat('HH:mm').format(msg.createdAt),
              style: TextStyle(
                color: AppColors.textMuted,
                fontSize: 9.5,
              ),
            ),
            const SizedBox(width: 4),
          ],

          // 吹き出し本体
          Flexible(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: isMe
                    ? AppColors.accentGold
                    : (AppColors.isDark ? AppColors.grey15 : AppColors.grey10),
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(14),
                  topRight: const Radius.circular(14),
                  bottomLeft: Radius.circular(isMe ? 14 : 3),
                  bottomRight: Radius.circular(isMe ? 3 : 14),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  // 投稿へのリプライや一言（V-Note）への引用がある場合のプレビュー
                  if (msg.replyNoteText != null && msg.replyNoteText!.isNotEmpty) ...[
                    Container(
                      margin: const EdgeInsets.only(bottom: 4),
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(4),
                        border: Border(
                          left: BorderSide(
                            color: isMe ? Colors.black54 : AppColors.accentGold,
                            width: 2,
                          ),
                        ),
                      ),
                      child: Text(
                        '💬 ${msg.replyNoteText}',
                        style: TextStyle(
                          fontSize: 10.5,
                          color: isMe ? Colors.black87 : AppColors.textSecondary,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                  Text(
                    msg.text,
                    style: TextStyle(
                      color: isMe ? Colors.black : AppColors.textPrimary,
                      fontSize: 13.5,
                      height: 1.3,
                      fontWeight: isMe ? FontWeight.w500 : FontWeight.normal,
                    ),
                  ),
                ],
              ),
            ),
          ),

          // 相手のメッセージの送信時刻（右側に配置）
          if (!isMe) ...[
            const SizedBox(width: 4),
            Text(
              DateFormat('HH:mm').format(msg.createdAt),
              style: TextStyle(
                color: AppColors.textMuted,
                fontSize: 9.5,
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// プレビューカード下部のヒントフッター
  Widget _buildFooterHint(BuildContext context, AppLocalizations l10n) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      alignment: Alignment.center,
      color: AppColors.isDark
          ? AppColors.grey15.withValues(alpha: 0.5)
          : AppColors.grey95.withValues(alpha: 0.5),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.touch_app_outlined, size: 13, color: AppColors.textMuted),
          const SizedBox(width: 4),
          Text(
            l10n.directChatPeekOpenChat,
            style: TextStyle(
              color: AppColors.textSecondary,
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  /// V EFFECT特化：ワンタップ応援スロット
  Widget _buildQuickCheerSection(
    BuildContext context,
    AppLocalizations l10n,
    List<String> quickCheers,
  ) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.isDark ? AppColors.bgElevated : AppColors.pureWhite,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: AppColors.isDark ? AppColors.grey20 : AppColors.grey85,
          width: 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 8),
            child: Row(
              children: [
                Text(
                  l10n.directChatPeekQuickCheer,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: AppColors.accentGold,
                    letterSpacing: -0.2,
                  ),
                ),
                if (_isSendingCheer) ...[
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.5,
                      color: AppColors.accentGold,
                    ),
                  ),
                ],
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            child: Row(
              children: quickCheers.map((cheer) {
                return Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: InkWell(
                    onTap: _isSendingCheer ? null : () => _sendQuickCheer(cheer),
                    borderRadius: BorderRadius.circular(20),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: AppColors.accentGold.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: AppColors.accentGold.withValues(alpha: 0.4),
                          width: 1,
                        ),
                      ),
                      child: Text(
                        cheer,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppColors.isDark ? AppColors.accentGold : Colors.brown.shade800,
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }

  /// クイックアクションメニューカード
  Widget _buildActionMenu(BuildContext context, AppLocalizations l10n, int unreadCount) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.isDark ? AppColors.bgElevated : AppColors.pureWhite,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: AppColors.isDark ? AppColors.grey20 : AppColors.grey85,
          width: 1,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 1. チャットを開く
          _buildActionItem(
            icon: Icons.chat_bubble_outline_rounded,
            title: l10n.directChatPeekOpenChat,
            onTap: _openChatRoom,
          ),
          Divider(
            height: 1,
            indent: 48,
            color: AppColors.isDark ? AppColors.grey15 : AppColors.grey85,
          ),

          // 2. 既読にする
          _buildActionItem(
            icon: Icons.done_all_rounded,
            title: l10n.directChatPeekMarkAsRead,
            iconColor: unreadCount > 0 ? AppColors.accentGold : AppColors.textSecondary,
            onTap: _markAsRead,
          ),
          Divider(
            height: 1,
            indent: 48,
            color: AppColors.isDark ? AppColors.grey15 : AppColors.grey85,
          ),

          // 3. プロフィールを見る
          _buildActionItem(
            icon: Icons.person_outline_rounded,
            title: l10n.directChatPeekViewProfile,
            onTap: _openProfile,
          ),
        ],
      ),
    );
  }

  /// アクションメニューの各行
  Widget _buildActionItem({
    required IconData icon,
    required String title,
    required VoidCallback onTap,
    Color? iconColor,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Icon(
              icon,
              size: 20,
              color: iconColor ?? AppColors.textPrimary,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 14.5,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              size: 18,
              color: AppColors.textMuted,
            ),
          ],
        ),
      ),
    );
  }
}
