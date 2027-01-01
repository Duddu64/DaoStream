# Roadmap de Implementação — DaoStream

## Base Concluída (Fases 1–8)
- [x] **Fase 1 — Protocolo NOSTR, Relays e Segurança**: kinds `35001–35003`, `AddressableCoordinate`, NIP-10/19, `NostrEventValidator` (SHA-256 + Schnorr), `NostrSigner`, `android:allowBackup="false"`, CSP Web, single-flight relays e fechamento de subscriptions.
- [x] **Fase 2 — Domínio, NIPs e Cache Offline-First**: `WorkEntity`, `ChapterEntity`, `ReviewEntity`, `ReadingListEntity`, `ReadingProgressEntity`, `ChapterCommentEntity`, `GenreTaxonomy`, `ImetaParser`, `IndexedLocalEventStore` (NIP-01/09), `Nip05Verifier`, `BlossomClient` e `OutboxRouter` (NIP-65).
- [x] **Fase 3 — UI/UX e Leitor**: Material 3 (Light/Dark/AMOLED), `AppShell` responsivo, `FeedScreen`, `CatalogScreen`, `WorkDetailScreen`, `LibraryScreen`, `ProfileScreen` e `ReaderScreen` (Vertical/RTL/LTR + zoom + comentários NIP-22).
- [x] **Fase 4 — Desempenho e Observabilidade**: `AppConfig` (`--dart-define`), `AppLogger`, `RelayTelemetry`, `PersistentLocalEventStore` em disco, `ImageMemoryTuning`.
- [x] **Fase 5 — Criptografia e Criadores**: NIP-44 v2, progresso cifrado NIP-78 (`kind: 30078`), signers NIP-46 (`bunker://`) e NIP-07 Web, Zaps NIP-57 (`9734`/`9735`), `PublishWorkScreen`.
- [x] **Fase 6 — Social Interativo e DMs**: reações NIP-25 (`7`), reposts NIP-18 (`6`/`16`), `ZapDialog`, `PublishChapterScreen` (`35002`) e DMs Gift-Wrapped NIP-17/59 (`MessagesScreen`).
- [x] **Fase 7 — NIP-55 Amber & Grafo Social**: signer nativo Android NIP-55 (`MainActivity.kt`), NIP-02 (`kind: 3`), abas Global/Seguindo, Mute NIP-51 (`10000`), `EditProfileSheet` (`0`) e `RelayManagerSheet` (`10002`).
- [x] **Fase 8 — Mídia Local Blossom & Relay Curado**: `LocalFileReader` (magic bytes), `BlossomUploadDialog`, BUD-03 (`10063`) e infra `relay/` (`strfry` + plugin `daostream_policy.py`).

---

## Plano Atual — Foco 100% na Aplicação

### Etapa 1 — Persistência Real de Biblioteca, Retomada de Leitura & Preferências
- [x] Limpar rascunhos pausados de `lib/bot/` e legados sem uso (`book.dart`, `manhua_mapper.dart`)
- [x] Persistência local + hidratação automática na `LibraryController` (recarregar listas NIP-51 `30003` e progresso cifrado NIP-78 `30078` no boot/login + sync com debounce)
- [x] Botão **"Continuar Leitura (Cap. X • Pág. Y)"** em `WorkDetailScreen` e retomada exata de página/scroll no `ReaderScreen`
- [x] Persistência de preferências do usuário em disco (tema Claro/Escuro/AMOLED, filtro NSFW, configurações do leitor)

### Etapa 2 — Ciclo Social Completo: Perfil Público, Seguir (NIP-02), Threads (NIP-10) & Contadores
- [x] Criar `UserProfileScreen` (avatar/banner, bio, NIP-05, botão **Seguir / Seguindo `kind: 3`**, **Enviar DM NIP-17**, **Zap**, abas Posts/Obras/Reviews)
- [x] Criar `PostThreadScreen` para abrir e responder threads **NIP-10** (`root` / `reply`)
- [x] Conectar contadores reais de curtidas/reposts/zaps no `PostCard`, tornar o chip da obra clicável para abrir `WorkDetailScreen`, vincular obra no `PostComposerSheet` e permitir **Excluir (NIP-09)** nos próprios eventos

### Etapa 3 — UX de Criador e Leitor Refinado
- [x] Seletor visual nativo de imagens/arquivos (`file_picker`) com **upload em lote** de páginas para Blossom e abertura direta de links oficiais (`url_launcher`)
- [x] Edição de obras (`35001`) e capítulos (`35002`) já publicados pelo criador
- [x] Melhorias no `ReaderScreen`: duplo-toque para zoom e zonas de toque configuráveis (esquerda/centro/direita)

### Etapa 4 — Paginação Infinita, Chat por Conversa & Notificações
- [x] *Infinite scroll* (`until` cursor) no Feed e no Catálogo + suporte a busca remota **NIP-50 (`search`)**
- [x] Agrupar `MessagesScreen` (NIP-17) em **Lista de Conversas → Tela de Chat por Contato**
- [x] Central de **Notificações** (respostas NIP-10/22, menções `#p`, curtidas NIP-25 e recibos de Zap NIP-57 validados)

### Polimento de Produção, Front-End & Release Android
- [x] Identidade visual **Minimalista Clean (Grafite & Azul-Ciano)** (`AppTheme`, poster-cards com `Hero` e gradient scrim, *backdrop* desfocado + `NestedScrollView` em `WorkDetailScreen`, faixa *Continuar lendo* em `LibraryScreen`, *skeletons* de carregamento e coluna centralizada para desktop/web)
- [x] Ícone e branding próprio do **DaoStream** aplicado em Android (`mipmap-*` + splash escuro), Web (`favicon.png`, `Icon-192/512`, `manifest.json`) e Windows (`app_icon.ico`, título da janela)
- [x] Configuração de release Android (`org.daostream.app`, permissão `INTERNET`, assinatura via `android/key.properties`, R8 `minifyEnabled` + `shrinkResources` + `proguard-rules.pro`, guia em `docs/release_android.md`) e build `app-release.apk` validado com `--dart-define=DAOSTREAM_ENV=prod`

---

## Backlog Futuro (Pausado para depois)
- [ ] Bot Curador CLI (`fetch` AniList/MangaDex, tradução com glossário, staging/edição e publicação curada)
- [x] Adaptador SQLite3 FTS5 implementando `ILocalEventStore` / `IManagedLocalEventStore` para grandes catálogos (com migração automática do cache JSON legado e fallback Web)

## Theme Factory & Wireframe Editorial (estilo Instagram)
- [x] Motor **Theme Factory** (`DaoThemeConfig`, presets incluindo **Phantom Spirit** com arte otimizada `assets/wallpapers/phantom_gengar.jpg`, seletor independente de cor Primária & Secundária + `#HEX`, 4 pacotes de ícones vetoriais nativos sem peso extra no APK e export/import JSON)
- [x] Camada raiz de plano de fundo otimizada (`ThemeWallpaperBackdrop` em único `RepaintBoundary` + `ResizeImage` `cacheWidth`, suporte a gradientes leves, galeria local e URL `https://`, controles de escurecimento e transparência de cards, preservando fundo sólido no `ReaderScreen`)
- [x] Wireframe estilo Instagram: barra de 5 destinos (`Feed`, `Explorar`, `Criar +` modal central, `Biblioteca`, `Perfil`), faixa horizontal de Stories no `FeedScreen`, grade densa de 3 colunas no `CatalogScreen` e `ProfileScreen` editorial com configurações técnicas movidas para `SettingsScreen`
- [x] Cobertura de testes unitários e de widgets (`theme_factory_and_wireframe_test.dart`, 83/83 passando + `flutter analyze` limpo)

## Integração com Bot Curador Oficial & Capítulos Bilíngues
- [x] Relays híbridos atualizados em `NostrRelayConfig.defaultRelays` (`wss://relay.primal.net` em 1º lugar + `wss://nos.lol` + `wss://nostr.mom`, com override `--dart-define=NOSTR_RELAYS=wss://relay.daostream.app,...` pronto para o strfry dedicado)
- [x] Identidade oficial do Bot Curador (`6c016bf48f3e70a631d38986bf6ee6dbdc6a519e08cecb84360456496cbd8b9d`), selo **Curadoria Oficial** em `WorkCard` e `WorkDetailScreen`, e chip de filtro **Curado** no Explorar (`CatalogScreen` + `CatalogController`)
- [x] Agrupamento inteligente de capítulos bilíngues (`PT-BR` / `EN`) em `WorkDetailScreen` com chips de filtro de idioma + pílulas clicáveis por tradução, e navegação no mesmo idioma + seletor de idioma no topo do `ReaderScreen` (`chapter_grouping.dart`)
- [x] Testes unitários e de widgets (`curated_catalog_and_bilingual_chapters_test.dart`, 86/86 passando + `flutter analyze` limpo)

## Leitor estilo Kotatsu & Resolvedor Plugável de Páginas
- [x] Motor `IChapterPageResolver` / `MangaDexChapterPageResolver` (`chapter_page_resolver.dart`): lê `imeta` nativo NOSTR/Blossom com custo zero, resolve capítulos MangaDex ao vivo via `/at-home/server/{id}` (Original vs Data Saver + cache TTL 10 min) e faz fallback automático no feed do MangaDex quando a obra tem `mangadex:<uuid>` mesmo que o evento aponte para link externo
- [x] Fallback de navegador integrado no app (`LaunchMode.inAppBrowserView`) + seletor de idioma alternativo na tela externa
- [x] Upgrade completo do `ReaderScreen` inspirado no **Kotatsu** (`reader_settings.dart` + `reader_screen.dart`): modos **Página Dupla (RTL/LTR)**, filtros de cor `ColorFilter.matrix` (**Brilho**, **Contraste**, **Escala de Cinza**, **Inverter Cores**, **Sépia**), **Margem lateral Webtoon**, **Auto-Scroll** com velocidade ajustável, **Atalhos de teclado**, **Barra discreta persistente** e **Lista rápida de capítulos** dentro do leitor
- [x] Cobertura de testes (`kotatsu_reader_and_resolver_test.dart`, 89/89 passando + `flutter analyze` limpo)

## Auto-Atualização In-App (GitHub Releases + Android FileProvider)
- [x] Serviço `AppUpdateService` (`app_update_service.dart` + `app_update_platform_io.dart`) consultando `GitHub Releases` (`Duddu64/DaoStream`, configurável via `--dart-define=UPDATE_REPO` ou `UPDATE_MANIFEST_URL`), comparação SemVer, download em streaming com progresso e validação de integridade **SHA-256** (`SHA256SUMS.txt` / release body)
- [x] Instalador nativo Android via `MethodChannel('app.daostream/updater')` + `FileProvider` (`MainActivity.kt`, `AndroidManifest.xml`, `file_paths.xml`) com verificação de permissão `REQUEST_INSTALL_PACKAGES` e leitura automática de `versionName`/`versionCode` do `PackageManager`
- [x] UI de atualização: checagem silenciosa na inicialização + `UpdateAvailableBanner` no `AppShell`, `UpdateDialog` com changelog/progresso/SHA-256 e cartão **Atualizações do App** em `SettingsScreen`
- [x] Workflow GitHub Actions `.github/workflows/release_android.yml` para build automático de APK + `SHA256SUMS.txt` + GitHub Release ao subir qualquer tag `v*`
- [x] Testes unitários e de widgets (`app_update_service_test.dart`, 92/92 passando + `flutter analyze` limpo)

## Download Offline de Capítulos (Leitura sem Internet)
- [x] Armazenamento local persistente (`offline_chapter_models.dart`, `offline_chapter_storage_io.dart`, canal nativo `getOfflineStorageDir` em `MainActivity.kt` usando `filesDir/daostream_offline` no Android com índice atômico `index_v1.json` e stub seguro para Web)
- [x] Fila de downloads (`OfflineDownloadController`) com progresso por página, fallback de mirrors Blossom/MangaDex, cancelamento limpo, persistência atômica antes de concluir e suporte a `enqueueBatch` ("Baixar tudo")
- [x] Leitura 100% offline-first no `ReaderScreen` (`MediaAsset.localFilePath` + `ResizeImage(FileImage(...))` sem chamadas de rede)
- [x] Controles de download individual + "Baixar tudo" na `WorkDetailScreen`, tela dedicada `DownloadsScreen` agrupada por obra com gerenciamento de espaço e atalhos com badge na `LibraryScreen` e `SettingsScreen`
- [x] Testes unitários e de widgets (`offline_downloads_test.dart`, 94/94 passando + `flutter analyze` limpo)

## Loja Comunitária do Theme Factory via NOSTR (`kind: 35004`)
- [x] Contrato `NostrKinds.daoStreamTheme = 35004` / `daostream.theme.v1` (`nostr_kinds.dart`, `community_theme.dart`, `community_theme_mapper.dart`) com sanitização estrita de URLs/paths remotos e tag NIP-31 `alt`
- [x] Repositório e controlador (`ThemeStoreRepository` + `ThemeStoreController`) com stream ao vivo, publicação assinada, busca e filtros (`Curados`, `Com Wallpaper`, `Escuro`, `AMOLED`, `Claro`)
- [x] Aba **Loja Comunidade** integrada na `ThemeFactoryScreen` (`community_theme_store_tab.dart`) com prévia visual, aplicação em 1 toque, curtida NIP-25, Zap NIP-57 ao criador, exclusão NIP-09 e upload automático de wallpaper da galeria para o **Blossom** ao publicar
- [x] Testes unitários e de widgets (`community_theme_store_test.dart`, 96/96 passando + `flutter analyze` limpo)

---

## Roadmap Revisado (M0 → M4)

### M0 — Fundação de Release & Assinatura Permanente
- [x] Gerar keystore de release permanente (`android/app/upload-keystore.jks` + `android/key.properties`, ambos no `.gitignore`) e pacote de secrets para o GitHub Actions
- [x] Endurecer `.github/workflows/release_android.yml` (falhar se secrets de assinatura faltarem + exibir SHA-256 do certificado) e criar `.github/workflows/ci.yml` (`flutter analyze` + `flutter test` em PRs e `main`)
- [x] Atualizar versão para `0.2.0+2` e validar build local assinado (`CN=DaoStream`)
- [x] Criar checklist de 15 validações em aparelho real (`docs/device_test_checklist.md`)
- [x] Configurar os 4 secrets no GitHub (`Settings → Secrets → Actions`) e subir tag `v0.2.0` para o primeiro teste real de auto-update

### M1 — Estabilização & Qualidade
- [x] Teste opt-in do resolvedor MangaDex contra a API real (`mangadex_live_integration_test.dart`) + backoff HTTP 429/503 e pausa gentil entre páginas nos downloads offline
- [x] Modularizar `reader_screen.dart` (`widgets/reader/*`) e `work_detail_screen.dart` (`widgets/work_detail/*`) em componentes menores
- [x] Substituir `catch (_) {}` silenciosos por logging estruturado (`AppLogger`) + tela de **Diagnóstico** (`DiagnosticsScreen`) com exportação de relatório
- [x] Internacionalização (`gen-l10n` + `l10n.yaml`): PT-BR + EN com seletor persistente em `SettingsScreen` (101/101 testes + `flutter analyze` limpo)

### M2 — Conteúdo, Relay Próprio & Fontes Plugáveis
- [x] Atualizar política `strfry` (`relay/policy/daostream_policy.py`) incluindo validação estrita do `kind: 35004` (`daostream.theme.v1`) e manter `wss://relay.daostream.app` + `https://blossom.daostream.app` em 1º lugar nos defaults híbridos
- [ ] Subir stack `strfry` + `blossom-server` em produção (`DaoStreamBot`) e ativar priorização de capítulos hospedados + painel `/status` no bot
- [x] Abstração de fontes plugáveis (`IChapterSource`, `NostrBlossomChapterSource`, `MangaDexChapterSource`, `ChapterSourceRegistry`) com flag de build `--dart-define=ENABLE_THIRD_PARTY_SOURCES=false`, toggles persistidos em `SettingsScreen` e diagnóstico em `DiagnosticsScreen` (106/106 testes + `flutter analyze` limpo)

### M3 — Engajamento Social
- [x] Stories automáticos de novos capítulos das obras da biblioteca (`ChapterUpdatesController` + faixa de Stories com badge `Cap. X` no `FeedScreen` abrindo direto no `ReaderScreen`)
- [x] Notificações locais de novos capítulos (`local_notification_service.dart` + canal nativo Android `app.daostream/notifications` em `MainActivity.kt` com `POST_NOTIFICATIONS`, categoria **Capítulos** na `NotificationsScreen` e switch em `SettingsScreen`)
- [x] Busca de usuários (`searchProfiles` no SQLite/memória + NIP-50 remoto + `npub1...` em `UserSearchSheet`), listas públicas NIP-51 compartilháveis (`showShareReadingListSheet`) e estatísticas de leitura (`ReadingStatsCard` no `ProfileScreen`) — 112/112 testes + `flutter analyze` limpo

### M4 — Distribuição & Sustentabilidade
- [x] Arquitetura híbrida de monetização e catálogo exclusivo em relays públicos: envelope autenticado **AES-256-GCM** (`catalog_envelope_crypto.dart` + `WorkMapper`/`ChapterMapper` + `reindexCatalogEvents()` no SQLite), cliente **NIP-98** (`gateway_session_service.dart` + `IAdProvider`), `MonetizationController` (com re-sync automático após login/troca de conta), `NativeAdCard` / `ReaderEndAdBanner` (desativados automaticamente para assinantes), `PlansScreen` (Gratuito / Plus / Pro), card de Gateway em `DiagnosticsScreen` e backend serverless gratuito em `cloudflare-worker/` (Cloudflare Workers + D1 + verificação BIP-340 Schnorr + **Mercado Pago Checkout Pro & Webhook HMAC-SHA256**)
- [x] Definir canais de distribuição (APK direto assinado via GitHub Releases + auto-update in-app + bundles Web/Windows; Play Store opcional futura com `ENABLE_THIRD_PARTY_SOURCES=false`)
- [x] Página de apoio via Zaps (NIP-57) 100% direto para criadores (`SupportCreatorsScreen` acessível por `PlansScreen` e `SettingsScreen`)
- [x] Builds automatizados Windows x64 e Web (`.github/workflows/release_web_and_windows.yml` com artifacts, SHA-256, anexação à GitHub Release e deploy opt-in no GitHub Pages)

---

## Roadmap Social, Vídeos & Políticas (S0 → S3)

### S0 — Base Legal, Compliance & Moderação Avançada
- [x] Commit do pacote de Afiliados Contextuais + Tracking Privacy-First + Painel Admin NIP-98 (`443ec5d`)
- [x] Documentos legais em `docs/legal/` (`TERMS_OF_USE.md`, `PRIVACY_POLICY.md`, `COMMUNITY_GUIDELINES.md`, `DMCA_POLICY.md`) + `LegalDocumentsScreen` com aceite versionado (`v2026-12`) e banner não-bloqueante no `AppShell`
- [x] Confirmação explícita **18+** antes de habilitar filtro NSFW em `SettingsScreen`
- [x] Modal categorizado de denúncia **NIP-56 (`kind: 1984`)** (`ReportContentSheet` com opção "Também silenciar autor") + **Palavras Silenciadas (NIP-51 `kind: 10000`)** integradas ao Feed e Configurações

### S1 — Rede Social Rica (Fotos, Carrossel, Hashtags, Menções & Bookmarks)
- [x] Posts com até 4 fotos (carrossel + zoom fullscreen + `imeta` Blossom + detecção de imagens inline)
- [x] Hashtags `#tag` clicáveis com filtro no Feed, menções `@usuario` (`p` tags), Bookmarks de posts (`kind: 10003`) e aba/grade de **Mídia** + **Posts Salvos** no Perfil

### S2 — Compartilhamento de Vídeos & Feed de Clipes/Reels (NIP-71 + Blossom)
- [x] Protocolo NIP-71 (`kind: 21/22`) + upload Blossom de MP4/WebM até 25 MB com progresso e poster
- [x] `PublishVideoScreen`, player leve no Feed e aba imersiva **Clipes/Reels** com pool de 1 player ativo

### S3 — Qualidade, Performance & Release `v0.4.0`
- [x] Auditoria de memória/performance (`cacheWidth` no carrossel de fotos, grade de mídia e posters de vídeo), enriquecimento do `DiagnosticsScreen` (LGPD, Start.io SDK, vídeo), atualização de `relay/policy/daostream_policy.py` (`21`, `22`, `1984`, `10003`) com testes Python, l10n PT/EN e bump para `v0.4.0+4`

---

## Roadmap Mobile First (`v0.5.0`)

### Etapa 1 — Start.io Resiliente & Reels/Social Interativo
- [x] Start.io Android: `preloadRewardedVideo` ao abrir `PlansScreen` + retry automático em `timeout`/`204`, `<provider StartAppFlutterHelper>` no `AndroidManifest.xml`, suporte a `npub1...` em `ADMIN_PUBKEYS` e switch remoto `sdk_test_mode` no Worker + `AdminAdsScreen`
- [x] Comentários **NIP-22 (`kind: 1111`)** em gaveta no `ReelsScreen`, **duplo toque para curtir** com coração animado (`DoubleTapHeartOverlay`) no `ReelsScreen` e fotos do `PostCard`, e aba **Clipes** (`CreatorClipsGridTab`) no `ProfileScreen` e `UserProfileScreen`

### Etapa 2 — Leitor Mobile Imersivo (Kotatsu/Mihon)
- [x] Tela cheia imersiva (`immersiveSticky`), navegação pelos botões de Volume (+/-) via canal nativo `app.daostream/device`, pré-carregamento deduplicado das próximas 3 páginas e `FLAG_KEEP_SCREEN_ON` durante leitura/Reels

### Etapa 3 — Offline UX & Compartilhamento Nativo Android (`v0.5.0`)
- [x] Faixa de status offline (`OfflineStatusBanner` + `ConnectivityManager` nativo) com atalho em 1 toque para Downloads Offline, compartilhamento nativo do Android (`Intent.ACTION_SEND`) em Posts, Clipes e Obras, e preparo da release `v0.5.0+6`

### Etapa 4 — Deep Links Nativos (`daostream://` e `nostr:`) & QR Code de Perfil/Obra
- [x] Codec NIP-19 puro-Dart (`npub`, `note`, `nprofile`, `nevent`, `naddr`) + parser/builders unificados `DaoStreamDeepLink` (`daostream://work|profile|post|clip` e `nostr:...`)
- [x] `<intent-filter>` Android (`daostream` e `nostr`) em `AndroidManifest.xml`, canal nativo `app.daostream/deeplink` em `MainActivity.kt` (`onCreate` + `onNewIntent`) e `DeepLinkService` multiplataforma
- [x] `DeepLinkNavigator` integrado ao `AppShell` (abre Perfil, Obra, Thread de Post ou Clipe/Reels com lookup cache-first + fallback em relay) e links de compartilhamento atualizados em Obras, Posts, Clipes e Perfis
- [x] `DaoQrCodeView` (ISO/IEC 18004 via `package:qr` com zona silenciosa garantida) e modais `showProfileQrSheet` / `showWorkQrSheet` / `showOpenDeepLinkSheet` integrados em `ProfileScreen`, `UserProfileScreen` e `WorkDetailScreen`

### Etapa 5 — Leitor Mobile Pro (Kotatsu / Mihon)
- [x] Gesto vertical de brilho na borda esquerda do `ReaderScreen` com HUD flutuante e controle nativo de brilho da janela Android (`setScreenBrightness`/`getScreenBrightness` em `MainActivity.kt`, restaurando o brilho do sistema ao sair)
- [x] Trava de orientação da tela (`Automático` / `Retrato` / `Paisagem`) configurável na gaveta do leitor e restaurada automaticamente no `dispose()`
- [x] Transição contínua entre capítulos (puxar no fim do capítulo Webtoon com indicador visual/háptico + avanço contínuo no fim do capítulo Horizontal/Página Dupla)
- [x] Menu de ações ao segurar qualquer página (`reader_page_actions_sheet.dart`): **Salvar página na galeria** (`MediaStore` `Pictures/DaoStream` sem permissão extra no Android 10+), **Compartilhar página** via Share Sheet nativo e **Copiar link da obra**

### Etapa 6 — Social 2.0 (Quote-Repost, Enquetes NIP-88 & Sequência de Leitura)
- [x] **Quote-Repost (NIP-18 `q` tag + `nostr:note1`):** parsing em `PostMapper`, cartão embutido clicável `QuotedPostEmbed` no `PostCard`, botão dedicado **Citar post** e prévia de citação no `PostComposerSheet`
- [x] **Enquetes da Comunidade (NIP-88 `kind: 1018` / `1068`):** criador de 2–4 opções + duração (`24h`/`3d`/`7d`) no `PostComposerSheet`, card interativo `PollCardWidget` com barras animadas de porcentagem, voto otimista instantâneo e atualização da política `relay/policy/daostream_policy.py`
- [x] **Sequência de Leitura (*Reading Streak*) & Histórico Cronológico:** `ReadingStreakController` persistido localmente, registro automático a cada capítulo lido em `LibraryController`, mini-calendário de 7 dias + contador de sequência no `ReadingStatsCard` e tela dedicada `ReadingHistoryScreen` acessível pelo Perfil e pela Biblioteca

### Etapa 7 — Resiliência de Monetização (Unity Ads + Cascata Automática Start.io → Unity)
- [x] Adaptador nativo Android **`UnitySdkAdAdapter`** (`unity_ads_plugin` + `UNITY_GAME_ID_ANDROID` via `--dart-define` / GitHub Secret + regras R8 ProGuard + consentimento LGPD/GDPR/CCPA)
- [x] **`WaterfallSdkAdAdapter`** + modo remoto **`auto`** no Gateway (`cloudflare-worker/src/ads.js`), Painel Admin e `MonetizationController`: pré-carrega ambos os SDKs em paralelo e faz failover automático de Rewarded Video e Interstitial (Start.io → Unity Ads) em caso de `204 No Fill` ou timeout, preservando zero inicialização para Plus/Pro e antes do consentimento LGPD

---

## Roadmap `v0.6.0` — Descoberta, Automação & Portabilidade

### Etapa 1 — Catálogo 2.0 & Descoberta Editorial
- [x] Motor local privado **`CatalogDiscoveryEngine`** (`catalog_discovery.dart`): recomendações personalizadas baseadas nos gêneros da biblioteca do usuário (peso 3× Favoritos, 2× Lendo/Concluídos, excluindo obras já salvas), ranking **Em Alta** e ordenação **Mais recentes / Em alta / Melhor avaliados (Bayesiana) / A–Z**
- [x] Filtros combinados no `CatalogController` & `CatalogScreen`: chips rápidos **`PT-BR`** / **`EN`**, modal **Filtros avançados & Ordenação** (Status da obra, Idioma, Ordenação e switch *"Ocultar obras já na biblioteca"*)
- [x] Seções editoriais **Recomendados para você** e **Em Alta na Comunidade** (`#1`/`#2`/`#3`) em `CustomScrollView` unificado + badges de status da biblioteca (`Lendo`, `Concluído`, `Na lista`), coração de favorito e nota `★` no `WorkCard`

### Etapa 2 — Leitor & Downloads 2.0 (Automação Mihon + Marcadores + Escala)
- [x] **Automação de Downloads:** detecção nativa Android de Wi-Fi (`isOnWifi` em `MainActivity.kt`), auto-download de novos capítulos em `ChapterUpdatesController` para obras em *Lendo/Favoritos* respeitando *Somente no Wi-Fi*, auto-limpeza de capítulos offline concluídos no `ReaderScreen` e cartão **Automação de Downloads** + botão *Verificar novos capítulos* na `DownloadsScreen`
- [x] **Marcadores de Páginas Favoritas (*Page Bookmarks*):** `PageBookmarksController` persistido localmente, botão de marcador na `ReaderTopBar` com contador, opções no menu de toque longo da página e gaveta `showReaderBookmarksSheet` com salto imediato para a cena salva
- [x] **Ajuste de Escala (`ReaderScaleMode`):** seletor *Ajustar à tela / Largura / Altura / Preencher* em `showReaderSettingsSheet` aplicado aos modos horizontal e página dupla

### Etapa 3 — Social & DMs 2.0 (Feed Em Alta, Busca Instantânea & Chat NIP-17 Rico)
- [x] **Feed Em Alta & Busca Instantânea:** aba **`Em Alta`** (*Trending*) no `FeedScreen` com pontuação local (`computeFeedTrendingScore`) e reuso da subscription Global (0ms, zero tráfego extra) + barra retrátil de busca instantânea (180ms debounce) filtrando texto, `#hashtags` e obras vinculadas (`filteredFeedPostsProvider`)
- [x] **Badge de DMs não lidas:** `DmReadTimestampsNotifier` + `unreadDirectMessagesCountProvider` exibindo contador no ícone de Mensagens do `FeedScreen` e em cada conversa da `MessagesScreen`, zerando automaticamente ao abrir ou responder o chat
- [x] **Chat NIP-17 Rico:** envio direto de **foto via Blossom** e seletor **Recomendar obra** (`daostream://work/naddr1...`) na `ConversationChatScreen` + bolhas ricas (`_RichDmBubbleContent`) com prévia/zoom de imagens HTTPS e **Work Card** clicável abrindo a `WorkDetailScreen`

### Etapa 4 — Backup Completo & Portabilidade (`.json` estilo Mihon) + `v0.6.0+7`
- [x] **Motor `DaoStreamBackupService` (`daostream.backup.v1`):** exporta e valida em JSON legível Biblioteca & Progresso, Sequência & Histórico de leitura, Marcadores de Página, Theme Factory, Palavras Silenciadas e Preferências do Leitor/Downloads — **sem nunca incluir chave privada (`nsec`)**
- [x] **Restauração segura (`Mesclar` vs `Substituir`):** métodos `restoreFromBackup` em `LibraryController`, `ReadingStreakController`, `PageBookmarksController` e `AppPreferencesController` preservando o progresso mais recente e aceite LGPD no modo Mesclar
- [x] **UI `BackupPortabilityCard` em `SettingsScreen`:** contadores ao vivo, exportação `.json` multiplataforma (`FilePicker.saveFile` + Share/Clipboard fallback), importação por arquivo ou colagem de JSON com modal de prévia/confirmação e bump da versão para **`v0.6.0+7`**

### Auditoria Completa de Estabilidade & Otimização Pré-Release (`v0.6.0` R1–R4)
- [x] **R1 (Ciclo de vida & Logs):** migrados 5 modais/dialogs (`messages_screen.dart`, `theme_factory_screen.dart`, `qr_code_sheet.dart`) para `StatefulWidget` com `TextEditingController.dispose()` seguro pós-animação e removidos os 2 `catch (_) {}` silenciosos restantes (`reels_screen.dart`, `video_player_card.dart`)
- [x] **R2 (RAM & GPU Anti-OOM):** aplicados `cacheWidth` (incluindo `cacheWidth: 180` no blur `sigma=20` da `WorkDetailScreen`, `320` na capa, `160` na `LibraryScreen`, `480`/`640` em loja/ads e `1440` nos visualizadores fullscreen) e `ResizeImage.resizeIfNeeded` nos avatares/miniaturas de `MessagesScreen`, `NotificationsScreen`, `ReelsScreen`, `SupportCreatorsScreen` e `UserSearchSheet`
- [x] **R3 (Rebuilds & Bateria):** seletores granulares `.select(...)` no `FeedScreen`, `RepaintBoundary` nos `PostCard` e `WorkCard`, e pausa automática do polling de conectividade (`15s`) em `DeviceOfflineNotifier` quando o app vai para segundo plano (`AppLifecycleListener`)
- [x] **R4 (Regressão & Build):** suíte `v06_audit_stability_test.dart`, validação completa Flutter + Worker + build Android APK debug

### Otimização de Performance & Concorrência (`P1–P4`)
- [x] **P1:** Deduplicação antes da verificação Schnorr + cache LRU global (4.000 IDs) em `NostrDataSource`, `LazyIndexedStack` no `AppShell`, e `ProfileBatchCoordinator` / `InteractionBatchCoordinator` (fim do N+1 de subscriptions WebSocket) + `workByCoordinateProvider` cache-first
- [x] **P2:** *Coalescing* (150–200ms) nos streams de Feed, Catálogo, Vídeos e Notificações + *debounce* de 220ms na busca do `CatalogScreen` + telemetria de relay agrupada
- [x] **P3:** `reindexCatalogEventsChunked` incremental (`NOT EXISTS` + lotes assíncronos de 20 itens), fast-path em memória no `SqliteFtsLocalEventStore`, PRAGMAs `cache_size=-8000` / `temp_store=MEMORY` e `ResizeImage` nos avatares e Stories
- [x] **P4:** Métrica `Cache Schnorr` no `DiagnosticsScreen` e suíte `performance_and_batching_test.dart`
