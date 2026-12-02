import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/nostr/nostr_kinds.dart';
import '../../core/nostr/nostr_parsers.dart';
import '../../core/providers/network.dart';
import '../../domain/entities/user_profile.dart';
import '../controllers/auth_controller.dart';
import '../controllers/profile_controller.dart';

/// Modal para editar e publicar metadados de perfil (`kind: 0` NIP-01 + NIP-24).
class EditProfileSheet extends ConsumerStatefulWidget {
  final UserProfileEntity? initialProfile;

  const EditProfileSheet({super.key, this.initialProfile});

  @override
  ConsumerState<EditProfileSheet> createState() => _EditProfileSheetState();
}

class _EditProfileSheetState extends ConsumerState<EditProfileSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _displayNameController;
  late final TextEditingController _aboutController;
  late final TextEditingController _pictureController;
  late final TextEditingController _nip05Controller;
  late final TextEditingController _lud16Controller;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final p = widget.initialProfile;
    _nameController = TextEditingController(text: p?.name ?? '');
    _displayNameController = TextEditingController(text: p?.displayName ?? '');
    _aboutController = TextEditingController(text: p?.about ?? '');
    _pictureController = TextEditingController(text: p?.pictureUrl ?? '');
    _nip05Controller = TextEditingController(text: p?.nip05 ?? '');
    _lud16Controller = TextEditingController(text: p?.lud16 ?? '');
  }

  @override
  void dispose() {
    _nameController.dispose();
    _displayNameController.dispose();
    _aboutController.dispose();
    _pictureController.dispose();
    _nip05Controller.dispose();
    _lud16Controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;

    final session = await ref.read(authControllerProvider.future);
    if (!mounted) return;
    if (!session.isAuthenticated) return;

    final payload = <String, dynamic>{
      if (_nameController.text.trim().isNotEmpty)
        'name': _nameController.text.trim(),
      if (_displayNameController.text.trim().isNotEmpty)
        'display_name': _displayNameController.text.trim(),
      if (_aboutController.text.trim().isNotEmpty)
        'about': _aboutController.text.trim(),
      if (NostrUrlValidator.sanitizeHttpsUrl(_pictureController.text) != null)
        'picture': NostrUrlValidator.sanitizeHttpsUrl(_pictureController.text),
      if (_nip05Controller.text.trim().isNotEmpty)
        'nip05': _nip05Controller.text.trim().toLowerCase(),
      if (_lud16Controller.text.trim().isNotEmpty)
        'lud16': _lud16Controller.text.trim().toLowerCase(),
    };

    setState(() => _saving = true);
    try {
      final event = await ref.read(nostrDataSourceProvider).publishEvent(
        kind: NostrKinds.metadata,
        content: jsonEncode(payload),
        tags: const [],
        signer: session.signer!,
      );
      ref.read(localEventStoreProvider).upsertEvent(event);
      ref.invalidate(profileByPubKeyProvider(session.pubKeyHex!));
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Erro ao publicar perfil kind: 0: $e')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(16, 8, 16, 16 + bottomInset),
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Editar perfil NOSTR (kind 0)',
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _displayNameController,
                decoration: const InputDecoration(
                  labelText: 'Nome de exibição',
                  hintText: 'Ex.: Leitor Murim',
                ),
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: _nameController,
                decoration: const InputDecoration(
                  labelText: 'Handle (@name)',
                ),
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: _aboutController,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Bio / Sobre',
                ),
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: _pictureController,
                decoration: const InputDecoration(
                  labelText: 'URL do avatar (https://)',
                ),
                validator: (v) {
                  if (v == null || v.trim().isEmpty) return null;
                  return NostrUrlValidator.isSafeHttpsUrl(v)
                      ? null
                      : 'Informe uma URL https:// válida.';
                },
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: _nip05Controller,
                decoration: const InputDecoration(
                  labelText: 'NIP-05 (opcional)',
                  hintText: 'nome@dominio.com',
                ),
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: _lud16Controller,
                decoration: const InputDecoration(
                  labelText: 'Endereço Lightning para Zaps (lud16)',
                  hintText: 'voce@getalby.com',
                ),
              ),
              const SizedBox(height: 14),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _saving ? null : _save,
                  icon: _saving
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.save_outlined),
                  label: Text(_saving ? 'Publicando...' : 'Salvar perfil'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
