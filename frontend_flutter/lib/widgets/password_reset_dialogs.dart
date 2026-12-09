import 'package:flutter/material.dart';

import '../core/theme/app_theme.dart';
import '../l10n/app_locale.dart';
import '../core/utils/error_text.dart';
import '../services/api_service.dart';

/// Demande d'un lien de réinitialisation par e-mail.
class ForgotPasswordDialog extends StatefulWidget {
  final ApiService apiService;
  final String initialEmail;

  const ForgotPasswordDialog({
    super.key,
    required this.apiService,
    this.initialEmail = '',
  });

  @override
  State<ForgotPasswordDialog> createState() => _ForgotPasswordDialogState();
}

class _ForgotPasswordDialogState extends State<ForgotPasswordDialog> {
  late final _emailCtrl = TextEditingController(text: widget.initialEmail);
  bool _busy = false;
  bool _sent = false;
  String? _error;

  @override
  void dispose() {
    _emailCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final email = _emailCtrl.text.trim();
    if (!email.contains('@') || !email.contains('.')) {
      setState(() => _error = tr('Veuillez saisir une adresse e-mail valide.'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.apiService.requestPasswordReset(email);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _sent = true;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = errText(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tr('Mot de passe oublié')),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: _sent
            ? Text(
                tr('Si un compte existe pour cette adresse, un e-mail contenant un lien de réinitialisation vient d’être envoyé. Le lien est valable 30 minutes. Pensez à vérifier vos courriers indésirables.'),
                key: const ValueKey('forgot-sent'),
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(tr(
                      'Saisissez l’adresse e-mail de votre compte : nous vous enverrons un lien pour choisir un nouveau mot de passe.')),
                  const SizedBox(height: 14),
                  TextField(
                    key: const ValueKey('forgot-email'),
                    controller: _emailCtrl,
                    enabled: !_busy,
                    keyboardType: TextInputType.emailAddress,
                    autofillHints: const [AutofillHints.email],
                    onSubmitted: (_) => _submit(),
                    decoration: InputDecoration(
                      labelText: tr('Adresse e-mail'),
                      prefixIcon: Icon(Icons.email_outlined, size: 19),
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppColors.dangerSoft,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: AppColors.danger.withValues(alpha: 0.3),
                        ),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.error_outline_rounded,
                              size: 16, color: AppColors.danger),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _error!,
                              key: const ValueKey('forgot-error'),
                              style: const TextStyle(
                                color: AppColors.dangerDark,
                                fontSize: AppText.body,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
      ),
      actions: _sent
          ? [
              FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(tr('Fermer')),
              ),
            ]
          : [
              TextButton(
                onPressed: _busy ? null : () => Navigator.of(context).pop(),
                child: Text(tr('Annuler')),
              ),
              FilledButton(
                key: const ValueKey('forgot-submit'),
                onPressed: _busy ? null : _submit,
                child: Text(_busy ? tr('Envoi…') : tr('Envoyer le lien')),
              ),
            ],
    );
  }
}

/// Choix d'un nouveau mot de passe à partir du jeton reçu par e-mail.
class ResetPasswordDialog extends StatefulWidget {
  final ApiService apiService;
  final String token;

  const ResetPasswordDialog({
    super.key,
    required this.apiService,
    required this.token,
  });

  @override
  State<ResetPasswordDialog> createState() => _ResetPasswordDialogState();
}

class _ResetPasswordDialogState extends State<ResetPasswordDialog> {
  final _passCtrl = TextEditingController();
  final _confirmCtrl = TextEditingController();
  bool _obscure = true;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _passCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final pass = _passCtrl.text;
    if (pass.length < 8) {
      setState(() =>
          _error = tr('Le mot de passe doit contenir au moins 8 caractères.'));
      return;
    }
    if (pass != _confirmCtrl.text) {
      setState(
          () => _error = tr('Les deux mots de passe ne sont pas identiques.'));
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.apiService
          .resetPassword(token: widget.token, newPassword: pass);
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = errText(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tr('Nouveau mot de passe')),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: AutofillGroup(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                key: const ValueKey('reset-password'),
                controller: _passCtrl,
                enabled: !_busy,
                obscureText: _obscure,
                autofillHints: const [AutofillHints.newPassword],
                decoration: InputDecoration(
                  labelText: tr('Nouveau mot de passe'),
                  helperText: tr('Minimum 8 caractères'),
                  prefixIcon: const Icon(Icons.key_outlined, size: 19),
                  suffixIcon: IconButton(
                    tooltip: _obscure ? tr('Afficher') : tr('Masquer'),
                    icon: Icon(
                        _obscure
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                        size: 19),
                    onPressed: () => setState(() => _obscure = !_obscure),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                key: const ValueKey('reset-confirm'),
                controller: _confirmCtrl,
                enabled: !_busy,
                obscureText: _obscure,
                autofillHints: const [AutofillHints.newPassword],
                onSubmitted: (_) => _submit(),
                decoration: InputDecoration(
                  labelText: tr('Confirmer le mot de passe'),
                  prefixIcon: Icon(Icons.key_outlined, size: 19),
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.dangerSoft,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: AppColors.danger.withValues(alpha: 0.3),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.error_outline_rounded,
                          size: 16, color: AppColors.danger),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _error!,
                          key: const ValueKey('reset-error'),
                          style: const TextStyle(
                            color: AppColors.dangerDark,
                            fontSize: AppText.body,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(false),
          child: Text(tr('Annuler')),
        ),
        FilledButton(
          key: const ValueKey('reset-submit'),
          onPressed: _busy ? null : _submit,
          child: Text(_busy ? tr('Enregistrement…') : tr('Enregistrer')),
        ),
      ],
    );
  }
}
