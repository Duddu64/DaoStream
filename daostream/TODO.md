# Roadmap de Implementação — DaoStream

- [x] **Fase 1 — Correções críticas de NOSTR, Relays e Segurança**
  - [x] Migrar obras de `30000` (colisão NIP-51) para `35001` com `AddressableCoordinate` (`kind:pubkey:d`)
  - [x] Parser NIP-10 (`root`/`reply`/`mention`), NIP-19 (`npub`/`nsec`) e validação de URLs `https://`
  - [x] `NostrEventValidator` (recalcula SHA-256 `id` + verifica assinatura Schnorr BIP-340 + anti-future-pinning)
  - [x] Abstração `NostrSigner`, proteção contra XSS no Web e `android:allowBackup="false"` + CSP Web
  - [x] Correção de leak de subscriptions (`onCancel -> close()`), single-flight `initRelays()` e feed acumulado/deduplicado

- [x] **Fase 2 — Modelagem de Domínio, NIPs Essenciais e Cache Local**
  - [x] Entidades completas (`WorkEntity`, `ChapterEntity`, `ReviewEntity`, `ReadingListEntity`, `ReadingProgressEntity`, `ChapterCommentEntity`, `MuteListEntity`) + `GenreTaxonomy`
  - [x] Mappers bidirecionais (`35001`, `35002`, `35003`, `30003`, `1111`, `0`, `10002`, `10000`, `5`, `1984`) e NIP-92 `imeta`
  - [x] `IndexedLocalEventStore` offline-first com reconciliação NIP-01/NIP-09 e busca local normalizada
  - [x] `Nip05Verifier`, `BlossomClient` (BUD-01/02/03) e `OutboxRouter` (NIP-65)

- [x] **Fase 3 — UI/UX Completa e Leitor**
  - [x] Design System Material 3 (Light / Dark / AMOLED) e `AppShell` responsivo (`NavigationBar` / `NavigationRail`)
  - [x] `FeedScreen` + `PostCard` (`kind: 0` + NIP-05 + NIP-36 + NIP-56) + `PostComposerSheet`
  - [x] `CatalogScreen`, `WorkDetailScreen` (Capítulos / Reviews / Discussão NIP-22), `LibraryScreen` (NIP-51) e `ProfileScreen`
  - [x] `ReaderScreen` (Vertical Webtoon / Horizontal RTL / LTR, zoom, filtro noturno AMOLED, fallback Blossom, comentários do capítulo)

- [x] **Fase 4 — Desempenho, Persistência, Observabilidade e Organização**
  - [x] `AppConfig` por ambiente (`--dart-define`), `AppLogger` e `RelayTelemetry` ao vivo
  - [x] Persistência atômica em disco (`FileCachePersistence` / stub Web) + `PersistentLocalEventStore` com hidratação no boot
  - [x] `ImageMemoryTuning` (`ImageCache` global + `cacheWidth` + `ResizeImage` + `cacheExtent` no leitor)
  - [x] Painel de saúde de relays e controle de cache na tela de Perfil
  - [x] Suíte de testes unitários e de widgets + `flutter analyze` zerado

## Fase 5 — Protocolo Avançado & Criadores (Concluída)
- [x] Criptografia **NIP-44 v2** (`secp256k1` ECDH + HKDF-SHA256 + ChaCha20 RFC 7539 + HMAC-SHA256 tempo constante) e sincronização privada de progresso (`kind: 30078`)
- [x] Signers externos: **NIP-46 (Nostr Connect / `bunker://`)** e **NIP-07 (`window.nostr` Web)** integrados no `AuthController` e `ProfileScreen`
- [x] Pagamentos/Zaps Lightning (**NIP-57** `kind: 9734`/`9735` com descoberta LNURL-pay e validação criptográfica de recibos)
- [x] Tela de publicação de obras (`PublishWorkScreen` — `kind: 35001`)

## Próximos Passos Opcionais
- [ ] Signer nativo Android **NIP-55 (Amber)** via Intent platform channel
- [ ] DMs privadas Gift-Wrapped (**NIP-17**) sobre o motor NIP-44 v2 já implementado
- [ ] Adaptador Drift/SQLite FTS5 implementando `ILocalEventStore` para grandes catálogos
- [ ] Tela de upload de capítulos (`kind: 35002`) com seleção de imagens e envio direto via `BlossomClient`
