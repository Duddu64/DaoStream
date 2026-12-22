import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../domain/entities/legal_policy.dart';
import '../controllers/preferences_controller.dart';

/// Central de Políticas de Uso, Privacidade (LGPD), Diretrizes da Comunidade
/// e Direitos Autorais (DMCA) com aceite versionado persistido localmente.
class LegalDocumentsScreen extends ConsumerStatefulWidget {
  final LegalDocumentType initialTab;
  final bool showAcceptBar;

  const LegalDocumentsScreen({
    super.key,
    this.initialTab = LegalDocumentType.termsOfUse,
    this.showAcceptBar = true,
  });

  @override
  ConsumerState<LegalDocumentsScreen> createState() =>
      _LegalDocumentsScreenState();
}

class _LegalDocumentsScreenState extends ConsumerState<LegalDocumentsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(
      length: LegalPolicies.all.length,
      vsync: this,
      initialIndex: LegalDocumentType.values.indexOf(widget.initialTab),
    );
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _copyCurrentDocument() async {
    final doc = LegalPolicies.all[_tabController.index];
    await Clipboard.setData(ClipboardData(text: doc.toPlainText()));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('${doc.type.label} copiado para a área de transferência.')),
    );
  }

  Future<void> _acceptPolicies() async {
    await ref.read(appPreferencesProvider.notifier).acceptLegalPolicies();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Termos de Uso e Políticas (v${LegalPolicies.currentVersion}) aceitos.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final prefs = ref.watch(appPreferencesProvider);
    final accepted = prefs.hasAcceptedCurrentLegal;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Políticas & Privacidade'),
        actions: [
          IconButton(
            tooltip: 'Copiar documento atual',
            icon: const Icon(Icons.copy_outlined),
            onPressed: _copyCurrentDocument,
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          tabs: [
            for (final doc in LegalPolicies.all) Tab(text: doc.type.label),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          for (final doc in LegalPolicies.all)
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
                  children: [
                    Row(
                      children: [
                        Chip(
                          avatar: const Icon(Icons.gavel_outlined, size: 16),
                          label: Text('Versão ${doc.version}'),
                          visualDensity: VisualDensity.compact,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'Atualizado em ${doc.updatedAtLabel}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    for (final section in doc.sections)
                      Card(
                        margin: const EdgeInsets.only(bottom: 10),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                section.title,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                section.body,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  height: 1.45,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    const SizedBox(height: 6),
                    Text(
                      'Contato oficial: ${LegalPolicies.contactEmail} • ${LegalPolicies.issuesUrl}',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
      bottomNavigationBar: widget.showAcceptBar
          ? SafeArea(
              child: Container(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                decoration: BoxDecoration(
                  color: cs.surface,
                  border: Border(
                    top: BorderSide(
                      color: cs.outlineVariant.withValues(alpha: 0.5),
                    ),
                  ),
                ),
                child: accepted
                    ? Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.verified_outlined,
                            color: cs.primary,
                            size: 18,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'Termos e Políticas v${LegalPolicies.currentVersion} aceitos',
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: cs.primary,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      )
                    : FilledButton.icon(
                        onPressed: _acceptPolicies,
                        icon: const Icon(Icons.check_circle_outline),
                        label: const Text(
                          'Li e concordo com os Termos e Políticas',
                        ),
                      ),
              ),
            )
          : null,
    );
  }
}
