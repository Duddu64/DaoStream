# DaoStream

Rede social descentralizada construída em **Flutter + Riverpod** sobre o protocolo **NOSTR**, voltada para leitores e criadores de **mangás, manhwas, manhuas e webtoons**.

---

## Arquitetura & Protocolo NOSTR

### NIPs & Specs suportados
- **NIP-01**: eventos, verificação criptográfica completa (**SHA-256 `id` + assinatura Schnorr BIP-340**), resolução *replaceable* e *addressable* (`kind:pubkey:d`).
- **NIP-05**: verificação DNS (`/.well-known/nostr.json` com `followRedirects = false` e cache TTL).
- **NIP-09 (`kind: 5`)**: reconciliação de deleções verificando autoria (`pubkey` original).
- **NIP-10**: parsing de threads (`root` / `reply` / `mention` + fallback posicional).
- **NIP-19**: codificação/decodificação `npub1...` e `nsec1...`.
- **NIP-22 (`kind: 1111`)**: discussões por obra e por capítulo sem poluir o feed global `kind: 1`.
- **NIP-24 (`kind: 0`)**: metadados estendidos de perfil (`display_name`, `banner`, `lud16`, `website`, `nip05`).
- **NIP-31 (`alt`) & NIP-32 (`L`/`l`)**: compatibilidade com outros clientes e labels de avaliação.
- **NIP-36 (`content-warning`)**: proteção interativa contra spoilers e conteúdo sensível.
- **NIP-51 (`kind: 10000` / `30003`)**: Mute List e Listas de Leitura (*Lendo agora, Pretendo ler, Concluídos, Em pausa, Abandonados, Favoritos*).
- **NIP-56 (`kind: 1984`)**: denúncias de spam, NSFW, DMCA/copyright e abuso.
- **NIP-65 (`kind: 10002`)**: Relay List Metadata e roteador Outbox/Inbox.
- **NIP-73 (`i`)**: identificadores externos (AniList, MAL, MangaDex) para evitar duplicação de obras.
- **NIP-78 (`kind: 30078`)**: payload versionado de progresso de leitura.
- **NIP-92 (`imeta`) & Blossom (BUD-01/02/03, `kind: 24242`)**: upload por hash SHA-256, espelhamento multi-servidor e fallback automático de mirrors no leitor.

### Extensões Customizadas DaoStream (Addressable `35001–35003`)
Para evitar colisão com **NIP-51 (`kind: 30000` Follow Sets)**, o domínio utiliza a faixa livre:
- `kind: 35001` (`daostream.work.v1`) — Obra (mangá/manhwa/manhua/webtoon/oneshot)
- `kind: 35002` (`daostream.chapter.v1`) — Capítulo (`creator_original` | `official_link` | `community_scanlation`)
- `kind: 35003` (`daostream.review.v1`) — Review editável (1 voto por autor/obra)

---

## Estrutura de Pastas

```text
lib/
├── core/
│   ├── config/          # AppConfig por ambiente (--dart-define)
│   ├── nostr/           # NostrKinds, parsers NIP-10/19/92, NostrEventValidator
│   ├── observability/   # AppLogger (ring buffer) e RelayTelemetry
│   ├── performance/     # ImageMemoryTuning (ImageCache + cacheWidth)
│   └── providers/       # Wiring DI com Riverpod
├── domain/
│   ├── entities/        # Work, Chapter, Review, ReadingList, ReadingProgress, Post, Profile, Moderation, GenreTaxonomy
│   ├── repositories/    # Interfaces (IFeedRepository, IWorkRepository, IProfileRepository, ILibraryRepository)
│   └── services/        # Abstração NostrSigner (LocalNostrSigner)
├── data/
│   ├── datasources/     # NostrDataSource, IndexedLocalEventStore, PersistentLocalEventStore (IO + Web stub)
│   ├── mappers/         # Mappers bidirecionais de todos os kinds
│   ├── repositories/    # Implementações offline-first
│   └── services/        # AuthService, Nip05Verifier, BlossomClient, OutboxRouter
└── presentation/
    ├── controllers/     # Feed, Catalog, WorkDetail, Library, Profile, Auth, Theme
    ├── screens/         # AppShell (responsivo), Feed, Catalog, WorkDetail, Reader (Vertical/RTL/LTR), Library, Profile
    ├── theme/           # Material 3 Light / Dark / AMOLED
    └── widgets/         # PostCard, WorkCard, SpoilerShield, PostComposerSheet
```

---

## Configuração por Ambiente & Execução

```bash
flutter pub get
flutter analyze
flutter test

# Exemplo com relays próprios e servidores Blossom:
flutter run \
  --dart-define=APP_ENV=prod \
  --dart-define=NOSTR_RELAYS=wss://relay.damus.io,wss://nos.lol,wss://relay.primal.net \
  --dart-define=BLOSSOM_SERVERS=https://blossom.primal.net,https://cdn.satellite.earth \
  --dart-define=MAX_IMAGE_CACHE_MB=80 \
  --dart-define=MAX_DECODED_IMAGE_WIDTH_PX=1440
```
