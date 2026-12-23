import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:v_effect/l10n/app_localizations.dart';

import '../config/app_colors.dart';
import '../services/wearable_capture_service.dart';
import '../widgets/responsive_container.dart';

/// ウェアラブル連携（Metaグラス・Apple Watch・Siri・アクションボタン）設定画面
///
/// ライト・ダーク両モード対応（AppColors の動的カラーを徹底適用）
class WearableSettingsScreen extends ConsumerStatefulWidget {
  const WearableSettingsScreen({super.key});

  @override
  ConsumerState<WearableSettingsScreen> createState() =>
      _WearableSettingsScreenState();
}

class _WearableSettingsScreenState
    extends ConsumerState<WearableSettingsScreen> {
  WearableSettings _settings = const WearableSettings();
  String _photoPermission = 'notDetermined';
  bool _loading = true;
  bool _scanning = false;

  @override
  void initState() {
    super.initState();
    _loadState();
  }

  Future<void> _loadState() async {
    final settings = await WearableCaptureService.instance.loadSettings();
    final perm = await WearableCaptureService.instance.getPhotoPermissionStatus();
    if (mounted) {
      setState(() {
        _settings = settings;
        _photoPermission = perm;
        _loading = false;
      });
    }
  }

  Future<void> _updateSettings(WearableSettings next) async {
    HapticFeedback.selectionClick();
    setState(() => _settings = next);
    await WearableCaptureService.instance.saveSettings(next);
  }

  Future<void> _requestPhotoPermission() async {
    HapticFeedback.lightImpact();
    final nextStatus =
        await WearableCaptureService.instance.requestPhotoPermission();
    if (mounted) {
      setState(() => _photoPermission = nextStatus);
    }
  }

  Future<void> _scanNow() async {
    if (_scanning) return;
    HapticFeedback.mediumImpact();
    setState(() => _scanning = true);
    try {
      final detected = await WearableCaptureService.instance
          .detectLatestMetaGlassPhoto(force: true, requestPermission: true);
      final perm =
          await WearableCaptureService.instance.getPhotoPermissionStatus();
      if (!mounted) return;
      setState(() => _photoPermission = perm);

      final l10n = AppLocalizations.of(context)!;
      if (detected != null) {
        // 検知結果を共通プロバイダーへそのまま反映してホーム画面で即投稿可能にする
        ref.read(detectedWearablePhotoProvider.notifier).setDetected(detected);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(l10n.wearableSettingsScanFound),
            behavior: SnackBarBehavior.floating,
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(l10n.wearableSettingsScanNotFound),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  String _permissionLabel(AppLocalizations l10n) {
    switch (_photoPermission) {
      case 'authorized':
        return l10n.wearableSettingsPermissionGranted;
      case 'limited':
        return l10n.wearableSettingsPermissionLimited;
      default:
        return l10n.wearableSettingsPermissionDenied;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;

    return Scaffold(
      backgroundColor: AppColors.bgBase,
      appBar: AppBar(
        backgroundColor: AppColors.bgBase,
        title: Text(
          l10n.wearableSettingsTitle,
          style: TextStyle(color: AppColors.textPrimary),
        ),
        iconTheme: IconThemeData(color: AppColors.textPrimary),
      ),
      body: ResponsiveContainer(
        child: _loading
            ? Center(
                child: CircularProgressIndicator(color: AppColors.accentGold),
              )
            : ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 48),
                children: [
                  // ── ヒーロー説明カード ──
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: AppColors.bgElevated,
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: AppColors.accentGold.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              Icons.bolt_rounded,
                              color: AppColors.accentGold,
                              size: 20,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                l10n.wearableSettingsHeroTitle,
                                style: TextStyle(
                                  color: AppColors.textPrimary,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          l10n.wearableSettingsHeroDesc,
                          style: TextStyle(
                            color: AppColors.textSecondary,
                            fontSize: 13,
                            height: 1.5,
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 20),

                  // ── Metaグラス・AI一発投稿トグル群 ──
                  Container(
                    decoration: BoxDecoration(
                      color: AppColors.bgSurface,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: AppColors.border, width: 0.8),
                    ),
                    child: Column(
                      children: [
                        SwitchListTile(
                          value: _settings.metaGlassDetectionEnabled,
                          activeThumbColor: AppColors.accentGold,
                          title: Text(
                            l10n.wearableSettingsMetaDetectTitle,
                            style: TextStyle(
                              color: AppColors.textPrimary,
                              fontWeight: FontWeight.w600,
                              fontSize: 14,
                            ),
                          ),
                          subtitle: Text(
                            l10n.wearableSettingsMetaDetectDesc,
                            style: TextStyle(
                              color: AppColors.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                          onChanged: (val) => _updateSettings(
                            _settings.copyWith(metaGlassDetectionEnabled: val),
                          ),
                        ),
                        Divider(height: 1, color: AppColors.border),
                        SwitchListTile(
                          value: _settings.smartAutoPostEnabled,
                          activeThumbColor: AppColors.accentGold,
                          title: Text(
                            l10n.wearableSettingsSmartAutoTitle,
                            style: TextStyle(
                              color: AppColors.textPrimary,
                              fontWeight: FontWeight.w600,
                              fontSize: 14,
                            ),
                          ),
                          subtitle: Text(
                            l10n.wearableSettingsSmartAutoDesc,
                            style: TextStyle(
                              color: AppColors.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                          onChanged: (val) => _updateSettings(
                            _settings.copyWith(smartAutoPostEnabled: val),
                          ),
                        ),
                        Divider(height: 1, color: AppColors.border),
                        SwitchListTile(
                          value: _settings.autoCaptionEnabled,
                          activeThumbColor: AppColors.accentGold,
                          title: Text(
                            l10n.wearableSettingsAutoCaptionTitle,
                            style: TextStyle(
                              color: AppColors.textPrimary,
                              fontWeight: FontWeight.w600,
                              fontSize: 14,
                            ),
                          ),
                          subtitle: Text(
                            l10n.wearableSettingsAutoCaptionDesc,
                            style: TextStyle(
                              color: AppColors.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                          onChanged: (val) => _updateSettings(
                            _settings.copyWith(autoCaptionEnabled: val),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 16),

                  // ── 写真権限＆今すぐスキャン ──
                  Container(
                    decoration: BoxDecoration(
                      color: AppColors.bgSurface,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: AppColors.border, width: 0.8),
                    ),
                    child: Column(
                      children: [
                        ListTile(
                          leading: Icon(
                            Icons.photo_library_outlined,
                            color: AppColors.accentGold,
                          ),
                          title: Text(
                            l10n.wearableSettingsPermissionTitle,
                            style: TextStyle(
                              color: AppColors.textPrimary,
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: Text(
                            _permissionLabel(l10n),
                            style: TextStyle(
                              color: _photoPermission == 'authorized'
                                  ? AppColors.accentGold
                                  : AppColors.textSecondary,
                              fontSize: 12,
                            ),
                          ),
                          trailing: Icon(
                            Icons.chevron_right,
                            color: AppColors.textMuted,
                          ),
                          onTap: _requestPhotoPermission,
                        ),
                        Divider(height: 1, color: AppColors.border),
                        Padding(
                          padding: const EdgeInsets.all(12),
                          child: SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                              onPressed: _scanning ? null : _scanNow,
                              icon: _scanning
                                  ? SizedBox(
                                      width: 16,
                                      height: 16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: AppColors.accentGold,
                                      ),
                                    )
                                  : Icon(
                                      Icons.radar_rounded,
                                      color: AppColors.accentGold,
                                      size: 18,
                                    ),
                              label: Text(
                                l10n.wearableSettingsCheckNow,
                                style: TextStyle(
                                  color: AppColors.textPrimary,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              style: OutlinedButton.styleFrom(
                                side: BorderSide(
                                  color: AppColors.accentGold.withValues(alpha: 0.5),
                                ),
                                padding: const EdgeInsets.symmetric(vertical: 12),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(12),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 24),

                  // ── Siri / Apple Watch / アクションボタン設定ガイド ──
                  Padding(
                    padding: const EdgeInsets.only(left: 4, bottom: 10),
                    child: Text(
                      l10n.wearableSettingsGuideSection,
                      style: TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  _GuideCard(
                    icon: Icons.mic_rounded,
                    title: l10n.wearableSettingsSiriPhraseTitle,
                    description: l10n.wearableSettingsSiriPhraseDesc,
                  ),
                  const SizedBox(height: 10),
                  _GuideCard(
                    icon: Icons.watch_rounded,
                    title: l10n.wearableSettingsActionButtonTitle,
                    description: l10n.wearableSettingsActionButtonDesc,
                  ),
                  const SizedBox(height: 14),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Text(
                      l10n.wearableSettingsSafetyNote,
                      style: TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 12,
                        height: 1.5,
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

class _GuideCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String description;

  const _GuideCard({
    required this.icon,
    required this.title,
    required this.description,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.bgSurface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border, width: 0.8),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: AppColors.accentGold.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 18, color: AppColors.accentGold),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  description,
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: 12,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
