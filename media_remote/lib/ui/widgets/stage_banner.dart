import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/session_store.dart';
import '../../features/stage/stage_status.dart';
import '../theme/app_theme.dart';

/// Banner besar status stage untuk perangkat ini.
class StageBanner extends ConsumerWidget {
  const StageBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final snapshot = ref.watch(stageSnapshotProvider);
    final deviceId = ref.watch(deviceIdProvider).value ?? '';

    final onAir = deviceId.isNotEmpty && snapshot.isDeviceOnAir(deviceId);
    final inPreview = deviceId.isNotEmpty && snapshot.isDeviceInPreview(deviceId);

    final (Color color, String title, String subtitle) = onAir
        ? (
            AppColors.onAir,
            'ON AIR',
            'Kamu sedang tampil di layar besar',
          )
        : inPreview
            ? (
                AppColors.preview,
                'PREVIEW',
                'Kamu siap dipromosikan ke Program',
              )
            : (
                AppColors.surfaceAlt,
                'STANDBY',
                'Belum tampil. Tekan "Minta Tampil" untuk masuk antrean.',
              );

    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      margin: const EdgeInsets.all(AppSpacing.lg),
      padding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.lg, vertical: AppSpacing.xl),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          if (onAir)
            BoxShadow(
              color: AppColors.onAir.withValues(alpha: 0.45),
              blurRadius: 18,
              spreadRadius: 1,
            ),
        ],
      ),
      child: Column(
        children: [
          Text(
            title,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 34,
              fontWeight: FontWeight.w800,
              letterSpacing: 3,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white, fontSize: 13),
          ),
        ],
      ),
    );
  }
}
