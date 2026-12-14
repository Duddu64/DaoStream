import 'package:flutter/widgets.dart';

import 'app_localizations.dart';
import 'app_localizations_pt.dart';

export 'app_localizations.dart';

final _fallbackPt = AppLocalizationsPt();

/// Acesso seguro às strings localizadas do DaoStream.
///
/// Quando um widget é montado em testes isolados sem `localizationsDelegates`,
/// faz fallback determinístico para Português (`AppLocalizationsPt`).
extension DaoStreamL10nX on BuildContext {
  AppLocalizations get l10n => AppLocalizations.of(this) ?? _fallbackPt;
}
