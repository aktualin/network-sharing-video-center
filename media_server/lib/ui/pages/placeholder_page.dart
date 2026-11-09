import 'package:fluent_ui/fluent_ui.dart';

import '../theme/app_theme.dart';
import '../widgets/widgets.dart';

/// Halaman sementara untuk fitur yang belum dibangun.
class PlaceholderPage extends StatelessWidget {
  const PlaceholderPage({
    super.key,
    required this.title,
    required this.icon,
    required this.phase,
  });

  final String title;
  final IconData icon;
  final String phase;

  @override
  Widget build(BuildContext context) {
    return ScaffoldPage(
      header: PageHeader(title: Text(title)),
      padding: const EdgeInsets.all(AppSpacing.xl),
      content: EmptyState(
        icon: icon,
        title: '$title belum tersedia',
        message: 'Dibangun pada $phase.',
      ),
    );
  }
}
