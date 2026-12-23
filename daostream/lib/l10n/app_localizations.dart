import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_pt.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations? of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations);
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegate, GlobalCupertinoLocalizations.delegate,
  /// and GlobalWidgetsLocalizations.delegate.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('pt'),
  ];

  /// No description provided for @appTitle.
  ///
  /// In pt, this message translates to:
  /// **'DaoStream'**
  String get appTitle;

  /// No description provided for @navFeed.
  ///
  /// In pt, this message translates to:
  /// **'Feed'**
  String get navFeed;

  /// No description provided for @navExplore.
  ///
  /// In pt, this message translates to:
  /// **'Explorar'**
  String get navExplore;

  /// No description provided for @navCreate.
  ///
  /// In pt, this message translates to:
  /// **'Criar'**
  String get navCreate;

  /// No description provided for @navLibrary.
  ///
  /// In pt, this message translates to:
  /// **'Biblioteca'**
  String get navLibrary;

  /// No description provided for @navProfile.
  ///
  /// In pt, this message translates to:
  /// **'Perfil'**
  String get navProfile;

  /// No description provided for @createSheetTitle.
  ///
  /// In pt, this message translates to:
  /// **'Criar no DaoStream'**
  String get createSheetTitle;

  /// No description provided for @createPostTitle.
  ///
  /// In pt, this message translates to:
  /// **'Novo post no Feed'**
  String get createPostTitle;

  /// No description provided for @createPostSubtitle.
  ///
  /// In pt, this message translates to:
  /// **'Publique recomendações, teorias ou vincule uma obra (kind: 1)'**
  String get createPostSubtitle;

  /// No description provided for @createVideoTitle.
  ///
  /// In pt, this message translates to:
  /// **'Publicar Vídeo / Clipe (NIP-71)'**
  String get createVideoTitle;

  /// No description provided for @createVideoSubtitle.
  ///
  /// In pt, this message translates to:
  /// **'Clipes verticais (Reels) ou reviews MP4/WebM até 25 MB'**
  String get createVideoSubtitle;

  /// No description provided for @createWorkTitle.
  ///
  /// In pt, this message translates to:
  /// **'Publicar nova obra'**
  String get createWorkTitle;

  /// No description provided for @createWorkSubtitle.
  ///
  /// In pt, this message translates to:
  /// **'Cadastre mangá, manhwa, manhua ou webtoon (kind: 35001)'**
  String get createWorkSubtitle;

  /// No description provided for @createThemeTitle.
  ///
  /// In pt, this message translates to:
  /// **'Theme Factory'**
  String get createThemeTitle;

  /// No description provided for @createThemeSubtitle.
  ///
  /// In pt, this message translates to:
  /// **'Personalize cores, ícones e plano de fundo do app'**
  String get createThemeSubtitle;

  /// No description provided for @settingsTitle.
  ///
  /// In pt, this message translates to:
  /// **'Configurações'**
  String get settingsTitle;

  /// No description provided for @settingsThemeAppearance.
  ///
  /// In pt, this message translates to:
  /// **'Tema e Aparência'**
  String get settingsThemeAppearance;

  /// No description provided for @settingsLanguageTitle.
  ///
  /// In pt, this message translates to:
  /// **'Idioma do aplicativo'**
  String get settingsLanguageTitle;

  /// No description provided for @settingsLanguageSystem.
  ///
  /// In pt, this message translates to:
  /// **'Sistema'**
  String get settingsLanguageSystem;

  /// No description provided for @settingsLanguagePt.
  ///
  /// In pt, this message translates to:
  /// **'Português (Brasil)'**
  String get settingsLanguagePt;

  /// No description provided for @settingsLanguageEn.
  ///
  /// In pt, this message translates to:
  /// **'English'**
  String get settingsLanguageEn;

  /// No description provided for @settingsIncludeNsfwTitle.
  ///
  /// In pt, this message translates to:
  /// **'Exibir obras sensíveis / NSFW no catálogo'**
  String get settingsIncludeNsfwTitle;

  /// No description provided for @settingsIncludeNsfwSubtitle.
  ///
  /// In pt, this message translates to:
  /// **'Preferência salva localmente entre sessões.'**
  String get settingsIncludeNsfwSubtitle;

  /// No description provided for @settingsRelaysHealthTitle.
  ///
  /// In pt, this message translates to:
  /// **'Saúde de Relays & Observabilidade'**
  String get settingsRelaysHealthTitle;

  /// No description provided for @settingsManageRelays.
  ///
  /// In pt, this message translates to:
  /// **'Gerenciar meus relays (NIP-65)'**
  String get settingsManageRelays;

  /// No description provided for @settingsDiagnosticsButton.
  ///
  /// In pt, this message translates to:
  /// **'Diagnóstico'**
  String get settingsDiagnosticsButton;

  /// No description provided for @settingsCachePerformanceTitle.
  ///
  /// In pt, this message translates to:
  /// **'Cache Local & Desempenho'**
  String get settingsCachePerformanceTitle;

  /// No description provided for @settingsSaveSnapshot.
  ///
  /// In pt, this message translates to:
  /// **'Salvar snapshot'**
  String get settingsSaveSnapshot;

  /// No description provided for @settingsOfflineDownloads.
  ///
  /// In pt, this message translates to:
  /// **'Downloads offline'**
  String get settingsOfflineDownloads;

  /// No description provided for @settingsClearCache.
  ///
  /// In pt, this message translates to:
  /// **'Limpar cache'**
  String get settingsClearCache;

  /// No description provided for @settingsUpdatesTitle.
  ///
  /// In pt, this message translates to:
  /// **'Atualizações do App'**
  String get settingsUpdatesTitle;

  /// No description provided for @settingsCheckUpdates.
  ///
  /// In pt, this message translates to:
  /// **'Verificar atualizações'**
  String get settingsCheckUpdates;

  /// No description provided for @settingsSourcesTitle.
  ///
  /// In pt, this message translates to:
  /// **'Fontes de Leitura (Plugáveis)'**
  String get settingsSourcesTitle;

  /// No description provided for @settingsSourcesThirdPartyDisabled.
  ///
  /// In pt, this message translates to:
  /// **'Fontes de terceiros desativadas neste build (somente NOSTR/Blossom e links oficiais).'**
  String get settingsSourcesThirdPartyDisabled;

  /// No description provided for @settingsSourceNativeBadge.
  ///
  /// In pt, this message translates to:
  /// **'Nativa'**
  String get settingsSourceNativeBadge;

  /// No description provided for @settingsSourceThirdPartyBadge.
  ///
  /// In pt, this message translates to:
  /// **'Terceiros'**
  String get settingsSourceThirdPartyBadge;

  /// No description provided for @diagnosticsTitle.
  ///
  /// In pt, this message translates to:
  /// **'Diagnóstico do App'**
  String get diagnosticsTitle;

  /// No description provided for @diagnosticsReadingSources.
  ///
  /// In pt, this message translates to:
  /// **'Fontes de Leitura'**
  String get diagnosticsReadingSources;

  /// No description provided for @diagnosticsSystemSummary.
  ///
  /// In pt, this message translates to:
  /// **'Resumo do Sistema'**
  String get diagnosticsSystemSummary;

  /// No description provided for @diagnosticsEnvironment.
  ///
  /// In pt, this message translates to:
  /// **'Ambiente'**
  String get diagnosticsEnvironment;

  /// No description provided for @diagnosticsStorageEngine.
  ///
  /// In pt, this message translates to:
  /// **'Motor de cache'**
  String get diagnosticsStorageEngine;

  /// No description provided for @diagnosticsOfflineDownloads.
  ///
  /// In pt, this message translates to:
  /// **'Downloads offline'**
  String get diagnosticsOfflineDownloads;

  /// No description provided for @diagnosticsCopyReport.
  ///
  /// In pt, this message translates to:
  /// **'Copiar relatório de diagnóstico'**
  String get diagnosticsCopyReport;

  /// No description provided for @diagnosticsReportCopied.
  ///
  /// In pt, this message translates to:
  /// **'Relatório de diagnóstico copiado para a área de transferência.'**
  String get diagnosticsReportCopied;

  /// No description provided for @diagnosticsBlossomServers.
  ///
  /// In pt, this message translates to:
  /// **'Servidores Blossom'**
  String get diagnosticsBlossomServers;

  /// No description provided for @diagnosticsRecentLogs.
  ///
  /// In pt, this message translates to:
  /// **'Logs Recentes'**
  String get diagnosticsRecentLogs;

  /// No description provided for @diagnosticsFilterAll.
  ///
  /// In pt, this message translates to:
  /// **'Todos'**
  String get diagnosticsFilterAll;

  /// No description provided for @diagnosticsFilterWarnings.
  ///
  /// In pt, this message translates to:
  /// **'Avisos+'**
  String get diagnosticsFilterWarnings;

  /// No description provided for @diagnosticsFilterErrors.
  ///
  /// In pt, this message translates to:
  /// **'Erros'**
  String get diagnosticsFilterErrors;

  /// No description provided for @diagnosticsNoLogs.
  ///
  /// In pt, this message translates to:
  /// **'Nenhum registro de log neste filtro.'**
  String get diagnosticsNoLogs;

  /// No description provided for @diagnosticsClearLogs.
  ///
  /// In pt, this message translates to:
  /// **'Limpar'**
  String get diagnosticsClearLogs;

  /// No description provided for @downloadsTitle.
  ///
  /// In pt, this message translates to:
  /// **'Downloads Offline'**
  String get downloadsTitle;

  /// No description provided for @readerSettingsTitle.
  ///
  /// In pt, this message translates to:
  /// **'Configurações do leitor'**
  String get readerSettingsTitle;

  /// No description provided for @readerReadingMode.
  ///
  /// In pt, this message translates to:
  /// **'Modo de leitura'**
  String get readerReadingMode;

  /// No description provided for @readerTapZones.
  ///
  /// In pt, this message translates to:
  /// **'Zonas de toque'**
  String get readerTapZones;

  /// No description provided for @readerColorFilters.
  ///
  /// In pt, this message translates to:
  /// **'Filtros de cor (estilo Kotatsu)'**
  String get readerColorFilters;

  /// No description provided for @readerReset.
  ///
  /// In pt, this message translates to:
  /// **'Resetar'**
  String get readerReset;

  /// No description provided for @readerAmoledBg.
  ///
  /// In pt, this message translates to:
  /// **'Fundo AMOLED (preto puro)'**
  String get readerAmoledBg;

  /// No description provided for @readerNightFilter.
  ///
  /// In pt, this message translates to:
  /// **'Filtro noturno'**
  String get readerNightFilter;

  /// No description provided for @readerBrightness.
  ///
  /// In pt, this message translates to:
  /// **'Brilho'**
  String get readerBrightness;

  /// No description provided for @readerContrast.
  ///
  /// In pt, this message translates to:
  /// **'Contraste'**
  String get readerContrast;

  /// No description provided for @commonCancel.
  ///
  /// In pt, this message translates to:
  /// **'Cancelar'**
  String get commonCancel;

  /// No description provided for @commonClose.
  ///
  /// In pt, this message translates to:
  /// **'Fechar'**
  String get commonClose;

  /// No description provided for @commonCopy.
  ///
  /// In pt, this message translates to:
  /// **'Copiar'**
  String get commonCopy;

  /// No description provided for @commonRemove.
  ///
  /// In pt, this message translates to:
  /// **'Remover'**
  String get commonRemove;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'pt'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'pt':
      return AppLocalizationsPt();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
