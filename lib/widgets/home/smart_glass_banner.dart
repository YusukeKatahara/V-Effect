import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:v_effect/l10n/app_localizations.dart';

import '../../config/app_colors.dart';
import '../../config/routes.dart';
import '../../providers/home_provider.dart';
import '../../providers/upload_provider.dart';
import '../../screens/camera_screen.dart';
import '../../services/wearable_capture_service.dart';

/// Metaグラス等で当日撮影された未投稿写真を自動検知した際に表示する
/// 「1タップ一発投稿バナー」。
///
/// - ライト・ダーク両モード対応（AppColors の動的カラーを使用）
/// - AI が推定したタスクを1タップで切り替え可能
/// - 誤爆リスクがある写真は警告バッジを表示して確認を促す
class SmartGlassBanner extends ConsumerStatefulWidget {
  const SmartGlassBanner({super.key});

  @override
  ConsumerState<SmartGlassBanner> createState() => _SmartGlassBannerState();
}

class _SmartGlassBannerState extends ConsumerState<SmartGlassBanner> {
  bool _isPosting = false;

  /// バナーに表示する最適なタスク名を決定する
  String _resolveTaskName(
    BuildContext context,
    DetectedWearablePhoto photo,
    HomeData? homeData,
  ) {
    if (photo.matchedTaskName != null && photo.matchedTaskName!.trim().isNotEmpty) {
      return photo.matchedTaskName!.trim();
    }
    return CameraScreen.computeEffectiveTaskName(
      homeData: homeData,
      defaultTaskName: AppLocalizations.of(context)!.cameraScreenTaskDefault,
    );
  }

  /// タスク選択ボトムシートを表示して1タップでタスクを変更
  Future<void> _showTaskPicker(
    BuildContext context,
    DetectedWearablePhoto photo,
    String currentTaskName,
  ) async {
    final homeData = ref.read(homeDataProvider).value;
    final candidates = CameraScreen.computeTaskCandidates(
      homeData: homeData,
      currentTaskName: currentTaskName,
    );
    final titles = <String>{
      ...candidates.map((t) => t.title),
      ...photo.candidateTasks,
    }.where((t) => t.trim().isNotEmpty).toList();

    if (titles.isEmpty) return;

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.bgElevated,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  AppLocalizations.of(context)!.smartGlassBannerChangeTask,
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 12),
                ...titles.map((title) {
                  final selected = title == currentTaskName;
                  return ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                    title: Text(
                      title,
                      style: TextStyle(
                        color: AppColors.textPrimary,
                        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      ),
                    ),
                    trailing: selected
                        ? Icon(Icons.check_circle_rounded, color: AppColors.accentGold)
                        : null,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      ref
                          .read(detectedWearablePhotoProvider.notifier)
                          .updateSelectedTask(title);
                      Navigator.pop(ctx);
                    },
                  );
                }),
              ],
            ),
          ),
        );
      },
    );
  }

  /// 1タップ一発投稿を実行（既存の UploadNotifier 経由で Live Activity 連動）
  Future<void> _handleInstantPost(
    BuildContext context,
    DetectedWearablePhoto photo,
    String taskName,
  ) async {
    if (_isPosting) return;
    setState(() => _isPosting = true);

    try {
      HapticFeedback.mediumImpact();
      final settings = await WearableCaptureService.instance.loadSettings();
      final caption = (settings.autoCaptionEnabled && photo.suggestedCaption.isNotEmpty)
          ? photo.suggestedCaption
          : null;

      await ref.read(detectedWearablePhotoProvider.notifier).dismissAndMarkHandled();

      await ref.read(uploadProvider.notifier).startUpload(
            imageBytes: photo.uploadImageBytes,
            taskName: taskName,
            caption: caption,
            captureSource: photo.captureSource,
          );

      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              AppLocalizations.of(context)!.smartGlassBannerPostedToast(taskName),
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isPosting = false);
    }
  }

  /// プレビュー編集画面（CameraScreen）へ写真とAI推定タスクを引き継いで遷移
  Future<void> _handleOpenEditor(
    BuildContext context,
    DetectedWearablePhoto photo,
    String taskName,
  ) async {
    HapticFeedback.lightImpact();
    final tempPath =
        await WearableCaptureService.instance.writeTempImageFile(photo.uploadImageBytes);
    final settings = await WearableCaptureService.instance.loadSettings();
    final initialCaption =
        (settings.autoCaptionEnabled && photo.suggestedCaption.isNotEmpty)
            ? photo.suggestedCaption
            : null;

    if (!context.mounted) return;
    final dynamic result = await Navigator.of(context).pushNamed(
      AppRoutes.camera,
      arguments: CameraScreenArgs(
        heroTaskName: taskName,
        initialImagePath: tempPath,
        initialCaption: initialCaption,
        captureSource: photo.captureSource,
      ),
    );

    if (result is Map && result['posted'] == true) {
      await ref.read(detectedWearablePhotoProvider.notifier).dismissAndMarkHandled();
    }
  }

  @override
  Widget build(BuildContext context) {
    final photo = ref.watch(detectedWearablePhotoProvider);
    final uploadState = ref.watch(uploadProvider);

    if (photo == null || uploadState.status == UploadStatus.uploading) {
      return const SizedBox.shrink();
    }

    final homeData = ref.watch(homeDataProvider).value;
    final taskName = _resolveTaskName(context, photo, homeData);
    final l10n = AppLocalizations.of(context)!;
    final isDark = AppColors.isDark;

    return AnimatedSize(
      duration: const Duration(milliseconds: 280),
      curve: Curves.easeOutCubic,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: photo.privacyRisk
                  ? AppColors.error.withValues(alpha: 0.55)
                  : AppColors.accentGold.withValues(alpha: 0.45),
              width: 1.0,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.35 : 0.08),
                blurRadius: 14,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
              child: Container(
                padding: const EdgeInsets.all(12),
                color: isDark
                    ? AppColors.bgElevated.withValues(alpha: 0.88)
                    : AppColors.bgSurface.withValues(alpha: 0.94),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        // 撮影写真の角丸サムネイル（タップで編集プレビューへ）
                        GestureDetector(
                          onTap: () => _handleOpenEditor(context, photo, taskName),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: Image.memory(
                              photo.thumbnailBytes,
                              width: 52,
                              height: 64,
                              fit: BoxFit.cover,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        // タイトル＆AI推定タスクチップ
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    Icons.visibility_rounded,
                                    size: 14,
                                    color: AppColors.accentGold,
                                  ),
                                  const SizedBox(width: 5),
                                  Expanded(
                                    child: Text(
                                      l10n.smartGlassBannerTitle,
                                      style: TextStyle(
                                        color: AppColors.textSecondary,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 5),
                              GestureDetector(
                                onTap: () => _showTaskPicker(context, photo, taskName),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: isDark
                                        ? Colors.white.withValues(alpha: 0.08)
                                        : Colors.black.withValues(alpha: 0.05),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: AppColors.border,
                                      width: 0.7,
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Flexible(
                                        child: Text(
                                          taskName,
                                          style: TextStyle(
                                            color: AppColors.textPrimary,
                                            fontSize: 13,
                                            fontWeight: FontWeight.w700,
                                          ),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      const SizedBox(width: 4),
                                      Icon(
                                        Icons.keyboard_arrow_down_rounded,
                                        size: 16,
                                        color: AppColors.textSecondary,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              if (photo.privacyRisk &&
                                  photo.privacyReason.isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text(
                                  l10n.smartGlassBannerPrivacyWarn(photo.privacyReason),
                                  style: TextStyle(
                                    color: AppColors.error,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                  ),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ],
                            ],
                          ),
                        ),
                        // スキップ（×）ボタン
                        IconButton(
                          icon: Icon(
                            Icons.close_rounded,
                            size: 18,
                            color: AppColors.textSecondary,
                          ),
                          visualDensity: VisualDensity.compact,
                          onPressed: () {
                            HapticFeedback.selectionClick();
                            ref
                                .read(detectedWearablePhotoProvider.notifier)
                                .dismissAndMarkHandled();
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    // アクションボタン行（編集 / 1タップ一発投稿）
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: _isPosting
                                ? null
                                : () => _handleOpenEditor(context, photo, taskName),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppColors.textPrimary,
                              side: BorderSide(color: AppColors.border),
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            child: Text(
                              l10n.smartGlassBannerEdit,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          flex: 2,
                          child: ElevatedButton.icon(
                            onPressed: _isPosting
                                ? null
                                : () => _handleInstantPost(context, photo, taskName),
                            icon: _isPosting
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: AppColors.pureBlack,
                                    ),
                                  )
                                : const Icon(
                                    Icons.local_fire_department_rounded,
                                    size: 16,
                                  ),
                            label: Text(
                              l10n.smartGlassBannerPostNow,
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.accentGold,
                              foregroundColor: AppColors.pureBlack,
                              elevation: 0,
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
