import 'package:fluent_ui/fluent_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/logger/app_logger.dart';
import '../../core/logger/log_filter.dart';
import '../theme/app_theme.dart';

/// Halaman Log (B11.1): filter level/sumber/HP, cari, auto-scroll, ekspor.
class LogPage extends ConsumerStatefulWidget {
  const LogPage({super.key});

  @override
  ConsumerState<LogPage> createState() => _LogPageState();
}

class _LogPageState extends ConsumerState<LogPage> {
  LogFilter _filter = const LogFilter(minLevel: LogLevel.info);
  bool _autoScroll = true;
  final _scroll = ScrollController();
  final _search = TextEditingController();
  String? _status;

  static const _mono = TextStyle(
    fontFamily: 'Cascadia Mono',
    fontFamilyFallback: ['Consolas', 'Menlo', 'monospace'],
    fontSize: 12,
    height: 1.35,
  );

  @override
  void dispose() {
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  static Color colorOf(LogLevel level) => switch (level) {
    LogLevel.debug => AppColors.textSecondary,
    LogLevel.info => AppColors.text,
    LogLevel.warn => const Color(0xFFFFB900),
    LogLevel.error => const Color(0xFFFF6B6B),
  };

  void _scrollToEnd() {
    if (!_autoScroll) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  Future<void> _export(List<LogEntry> entries) async {
    final path = await ref.read(loggerProvider.notifier).exportToFile(entries);
    if (!mounted) return;
    setState(
      () => _status = path == null
          ? 'Gagal mengekspor: folder data belum siap'
          : 'Diekspor ${entries.length} baris ke $path',
    );
  }

  Future<void> _copy(List<LogEntry> entries) async {
    await Clipboard.setData(
      ClipboardData(text: ref.read(loggerProvider.notifier).export(entries)),
    );
    if (!mounted) return;
    setState(() => _status = '${entries.length} baris disalin ke clipboard');
  }

  @override
  Widget build(BuildContext context) {
    final all = ref.watch(loggerProvider);
    final entries = _filter.apply(all);
    final devices = LogFilter.devicesIn(all);
    _scrollToEnd();

    return ScaffoldPage(
      header: PageHeader(
        title: const Text('Log'),
        commandBar: ToggleSwitch(
          checked: _autoScroll,
          content: const Text('Auto-scroll', style: TextStyle(fontSize: 12)),
          onChanged: (v) => setState(() => _autoScroll = v),
        ),
      ),
      content: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.l),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: AppSpacing.s,
              runSpacing: AppSpacing.s,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ComboBox<LogLevel>(
                  value: _filter.minLevel,
                  items: [
                    for (final l in LogLevel.values)
                      ComboBoxItem(
                        value: l,
                        child: Text('≥ ${l.name.toUpperCase()}'),
                      ),
                  ],
                  onChanged: (l) =>
                      setState(() => _filter = _filter.copyWith(minLevel: l)),
                ),
                ComboBox<String?>(
                  value: _filter.source,
                  items: [
                    const ComboBoxItem(
                      value: null,
                      child: Text('Semua sumber'),
                    ),
                    for (final s in LogSource.all)
                      ComboBoxItem(value: s, child: Text(s)),
                  ],
                  onChanged: (s) => setState(
                    () => _filter = s == null
                        ? _filter.copyWith(clearSource: true)
                        : _filter.copyWith(source: s),
                  ),
                ),
                ComboBox<String?>(
                  value: devices.contains(_filter.deviceId)
                      ? _filter.deviceId
                      : null,
                  items: [
                    const ComboBoxItem(value: null, child: Text('Semua HP')),
                    for (final d in devices)
                      ComboBoxItem(value: d, child: Text(d)),
                  ],
                  onChanged: (d) => setState(
                    () => _filter = d == null
                        ? _filter.copyWith(clearDevice: true)
                        : _filter.copyWith(deviceId: d),
                  ),
                ),
                SizedBox(
                  width: 260,
                  child: TextBox(
                    controller: _search,
                    placeholder: 'Cari teks atau ID HP',
                    onChanged: (q) =>
                        setState(() => _filter = _filter.copyWith(query: q)),
                  ),
                ),
                Button(
                  onPressed: entries.isEmpty ? null : () => _copy(entries),
                  child: const Text('Salin'),
                ),
                Button(
                  onPressed: entries.isEmpty ? null : () => _export(entries),
                  child: const Text('Ekspor .txt'),
                ),
                Button(
                  onPressed: all.isEmpty
                      ? null
                      : () {
                          ref.read(loggerProvider.notifier).clear();
                          setState(() => _status =
                              'Log di layar dikosongkan (file harian tetap)');
                        },
                  child: const Text('Bersihkan'),
                ),
                Text(
                  '${entries.length} / ${all.length} baris',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
              ],
            ),
            if (_status != null)
              Padding(
                padding: const EdgeInsets.only(top: AppSpacing.s),
                child: Text(
                  _status!,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
            const SizedBox(height: AppSpacing.s),
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  color: const Color(0xFF181818),
                  borderRadius: BorderRadius.circular(AppRadius.card),
                  border: Border.all(color: AppColors.border),
                ),
                child: entries.isEmpty
                    ? const Center(
                        child: Text(
                          'Tidak ada baris yang cocok dengan filter',
                          style: TextStyle(color: AppColors.textSecondary),
                        ),
                      )
                    : ListView.builder(
                        controller: _scroll,
                        padding: const EdgeInsets.all(AppSpacing.s),
                        itemCount: entries.length,
                        itemBuilder: (context, i) {
                          final e = entries[i];
                          return SelectableText(
                            e.format(),
                            style: _mono.copyWith(color: colorOf(e.level)),
                          );
                        },
                      ),
              ),
            ),
            const SizedBox(height: AppSpacing.m),
          ],
        ),
      ),
    );
  }
}
