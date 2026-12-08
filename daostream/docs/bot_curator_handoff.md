# DaoStream Curator Bot — Especificação, Decisões & Lista de Tarefas

Documento de referência para o repositório separado do **Bot Curador do DaoStream** (ex.: `daostream-bot`), responsável por buscar, filtrar, traduzir, permitir revisão/edição humana em *staging* e publicar obras, capítulos e avisos na rede **NOSTR** no contrato exato consumido pelo app **DaoStream**.

---

## 1. O que já foi decidido até o momento

1. **Projeto separado:** o bot vive em um repositório/serviço independente do app Flutter (`daostream`), podendo rodar localmente via CLI, em servidor/VPS ou via Docker/cron.
2. **Usuário/Identidade NOSTR dedicada:**
   - O bot possui seu próprio par de chaves (`nsec` armazenada exclusivamente em `.env` / variável de ambiente, nunca commitada).
   - Publica seu perfil `kind: 0` transparente (nome com indicação `[Bot]`, bio explicando fontes/critérios, avatar próprio, NIP-05 opcional e tag `["bot", "true"]`).
3. **Fluxo em 4 estágios com curadoria humana (sem publicar lixo direto):**
   - **Stage 1 — `fetch` + `filter`**: coleta metadados de fontes públicas (AniList GraphQL, MangaDex API, etc.), aplica filtros de qualidade/tipo/NSFW e salva em *staging* local.
   - **Stage 2 — `translate`**: traduz sinopses/notas para PT-BR (ou idioma alvo) com suporte a **glossário customizável** (termos de manhua/xianxia/murim) e normaliza gêneros para a taxonomia canônica do DaoStream.
   - **Stage 3 — `review / edit`**: permite revisão e edição manual dos itens em *staging* (título, sinopse, capa, tags, rating, capítulos) e aprovação/rejeição antes de ir para a rede.
   - **Stage 4 — `publish`**: espelha capas/imagens no **Blossom** (BUD-01/02, assinado com `kind: 24242`), assina os eventos NOSTR e publica apenas o que foi aprovado e sofreu alteração real (idempotência por hash + `d`-tag determinístico).
4. **Interoperabilidade estrita com o app DaoStream:**
   - Todos os eventos publicados devem passar integralmente pelo `NostrEventValidator` (SHA-256 + Schnorr BIP-340), `WorkMapper`, `ChapterMapper` e pela política `relay/policy/daostream_policy.py` do relay `strfry`.

### Pontos em aberto para fechar na criação do novo projeto
- **Stack do bot:** Python (`asyncio` + `httpx` + SQLite + fácil evolução para OCR/tradução de imagens) vs. TypeScript/Node (`nostr-tools` + painel web local leve) vs. Dart CLI.
- **Interface de edição do *staging*:** arquivos locais editáveis (YAML/JSON/Markdown) + CLI, ou interface Web local (`localhost`) com cards de revisão/edição.
- **Provedor de tradução:** LLM local (Ollama), API (Gemini / OpenAI / DeepL) ou LibreTranslate self-hosted.
- **Escopo de capítulos:** apenas metadados `35001` + links oficiais `35002 (official_link)`, ou também upload de páginas/imagens no Blossom e futuro pipeline de tradução de balões (OCR + *inpainting* + *typesetting*).

---

## 2. Contrato de Protocolo NOSTR do DaoStream (obrigatório)

### 2.1 Kinds suportados pelo app
| Kind | Schema | Uso |
|---|---|---|
| `0` | NIP-01 | Perfil do usuário-bot (`name`, `display_name`, `about`, `picture`, `nip05`, `bot`) |
| `1` | NIP-01 / NIP-36 | Posts de divulgação/novidades no Feed (tags `t` como `manhua`/`manga`/`manhwa`/`webtoon` + tag `a` apontando para a obra `35001:<pk>:<d>`) |
| `35001` | `daostream.work.v1` | **Obra** (Addressable: substituível mantendo o mesmo `d`-tag) |
| `35002` | `daostream.chapter.v1` | **Capítulo** (Addressable vinculado à obra via tag `a`) |
| `24242` | BUD-01 / BUD-02 | Autorização efêmera de upload no servidor **Blossom** |

### 2.2 Tags canônicas de Obra (`kind: 35001`)
- `content`: sinopse estendida (texto limpo, sem HTML).
- `tags`:
  - `["d", "<slug-deterministico>"]` *(ex.: `anilist-105398` — evita duplicatas ao republicar)*
  - `["schema", "daostream.work.v1"]`
  - `["title", "<título principal>"]`
  - `["alt-title", "<título alternativo>", "<lang opcional>"]` *(repetível)*
  - `["work-type", "manga" | "manhwa" | "manhua" | "webtoon" | "oneshot"]`
  - `["reading-dir", "vertical" | "rtl" | "ltr"]`
  - `["status", "ongoing" | "completed" | "hiatus" | "cancelled"]`
  - `["rating-content", "suggestive" | "nsfw"]` *(omitir se `safe`)*
  - `["lang", "<idioma original: ja|ko|zh|en|pt-BR>"]`
  - `["year", "<ano 1900..2100>"]`
  - `["author", "<nome>", "<pubkey opcional>"]` *(repetível)*
  - `["artist", "<nome>", "<pubkey opcional>"]` *(repetível)*
  - `["summary", "<resumo curto>"]`
  - `["image", "https://..."]` *(obrigatório `https://` público, nunca localhost/IP privado)*
  - `["imeta", "url https://...", "m image/webp", "x <sha256>", "dim <w>x<h>", "fallback https://..."]`
  - `["t", "<slug-de-genero-canonico>"]` *(repetível)*
  - `["i", "anilist:<id>"]` / `["i", "mal:<id>"]` / `["i", "mangadex:<uuid>"]` *(NIP-73)*
  - `["r", "https://...", "official"]` *(links oficiais `https://`)*
  - `["content-warning", "<motivo>"]` *(NIP-36, obrigatório quando `nsfw`)*
  - `["alt", "<descrição legível para clientes genéricos (NIP-31)>"]`

### 2.3 Tags canônicas de Capítulo (`kind: 35002`)
- `content`: notas de lançamento opcionais.
- `tags`:
  - `["d", "<work_d>:v<vol_ou_0>:c<num>:<lang>"]`
  - `["schema", "daostream.chapter.v1"]`
  - `["a", "35001:<work_pubkey>:<work_d>", "<relay_hint>", "work"]`
  - `["volume", "<num>"]` *(opcional)*
  - `["chapter", "<num decimal, ex.: 10 ou 10.5>"]`
  - `["title", "<título do capítulo>"]`
  - `["lang", "pt-BR" | "en" | ...]`
  - `["source", "official_link" | "creator_original" | "community_scanlation"]`
  - `["group", "<estúdio/editora/grupo>", "<pubkey opcional>"]`
  - `["published_at", "<unix_timestamp_segundos>"]`
  - `["r", "https://...", "official"]` *(obrigatório se `official_link`)*
  - `["imeta", "url https://...", "m image/webp", "x <sha256>", ...]` *(1 por página na ordem de leitura, para `creator_original` / `community_scanlation`)*
  - `["content-warning", "<motivo>"]` *(opcional)*
  - `["alt", "Capítulo <num> (<lang>) — <título>"]`

### 2.4 Vocabulário canônico de Gêneros (`t`)
`action`, `adventure`, `comedy`, `cultivation`, `drama`, `fantasy`, `historical`, `horror`, `isekai`, `josei`, `martial-arts`, `murim`, `mystery`, `psychological`, `regression`, `romance`, `sci-fi`, `seinen`, `shoujo`, `shounen`, `slice-of-life`, `sports`, `supernatural`, `system`, `thriller`.

---

## 3. Lista de Tarefas do Bot Curador (Roadmap por Etapas)

### Fase 0 — Fundação & Identidade do Bot
- [ ] Definir stack (`Python` ou `TypeScript/Node`) e inicializar repositório `daostream-bot` com `.env.example`, `.gitignore`, linter e testes.
- [ ] Implementar gerenciamento seguro de chaves (`nsec` via env, geração de nova chave para o bot, conversão `npub`/hex).
- [ ] Implementar cliente NOSTR mínimo (assinatura Schnorr BIP-340, validação de evento, envio WebSocket multi-relay com ACK `OK` e rate-limiting).
- [ ] Implementar comando `profile publish` para publicar/atualizar o perfil `kind: 0` do bot na rede.
- [ ] Criar banco SQLite local do bot (tabelas `staging_works`, `staging_chapters`, `published_hashes`, `glossary_terms`, `sync_runs`).

### Fase 1 — Ingestão (`fetch`) & Filtros (`filter`)
- [ ] Implementar conector **AniList GraphQL** (busca por popularidade, trending, busca textual, gênero, país `JP`/`KR`/`CN`, paginação e respeito a rate limit).
- [ ] Implementar conector **MangaDex API** (metadados multilíngue, links oficiais e lista de capítulos).
- [ ] Implementar normalizador de metadados (mapeamento de `work-type`, `reading-dir`, `status`, `rating-content`, sanitização de HTML nas sinopses e normalização de gêneros para a taxonomia do DaoStream).
- [ ] Implementar motor de filtros configurável (`filters.yaml`: nota mínima, idiomas aceitos, tags bloqueadas, política NSFW/NIP-36, deduplicação por `anilist`/`mal`/`mangadex` ID).
- [ ] Implementar comando `fetch` salvando candidatos com status `draft` no staging.

### Fase 2 — Tradução com Glossário (`translate`)
- [ ] Definir interface plugável de tradutor (`ITranslator`) com provedores: **Ollama (local)**, **Gemini / OpenAI**, **DeepL** e **LibreTranslate**.
- [ ] Criar suporte a **glossário editorial** (`glossary.yaml` / SQLite) preservando nomes próprios e padronizando termos de manhua/xianxia/murim (*Qi*, *Dantian*, *Cultivo*, *Reino*, *Seita*).
- [ ] Implementar limpeza pós-tradução (remoção de artefatos de prompt, preservação de parágrafos, geração de `summary` curto + sinopse estendida).
- [ ] Implementar comando `translate` processando itens `draft` → `translated` com cache para não retraduzir textos inalterados.

### Fase 3 — Revisão & Edição Humana (`review / edit`)
- [ ] Implementar fluxo de edição do *staging* (exportar/importar YAML/Markdown editável e/ou painel Web local em `localhost` listando capas, títulos, sinopse original vs. traduzida, tags e status).
- [ ] Permitir ações por item: **Editar**, **Aprovar (`approved`)**, **Rejeitar (`rejected`)** e **Reverter para rascunho**.
- [ ] Validar cada item contra o schema `daostream.work.v1` / `daostream.chapter.v1` antes de permitir aprovação (URLs `https://`, campos obrigatórios, NSFW com `content-warning`).

### Fase 4 — Espelhamento Blossom & Publicação Idempotente (`publish`)
- [ ] Implementar cliente **Blossom (BUD-01/02)**: download seguro de capas, conversão/otimização opcional para WebP, cálculo SHA-256 `x`, assinatura de `kind: 24242` e upload com fallback de mirrors.
- [ ] Implementar comando `publish --dry-run` (mostra exatamente os JSONs `kind: 35001` / `35002` / `1` que seriam enviados sem publicar).
- [ ] Implementar `publish` real com controle de hash de payload (só republica se houve mudança), espaçamento entre envios (*backoff*/rate limit) e log de ACKs por relay.
- [ ] Opcional: gerar post resumo `kind: 1` no Feed anunciando novas obras/capítulos recém-curados com a tag `a` da obra.

### Fase 5 — Automação & Operação Contínua
- [ ] Modo agendado (`cron` / Docker Compose) para sincronizar lançamentos e atualizar status (`ongoing` → `completed` / `hiatus`) de obras já curadas.
- [ ] Integração com o relay curado `strfry` (adicionar `pubkey` do bot como curador confiável em `relay/policy/daostream_policy.py`).
- [ ] Relatório de saúde (obras publicadas, falhas de relay/Blossom, itens aguardando revisão).

### Fase 6 (Opcional / Futuro) — Edição e Tradução de Páginas (Imagens)
- [ ] Pipeline modular para páginas de capítulos permitidos/licenciados: detecção de balões + OCR (Manga-OCR/PaddleOCR) → tradução contextual com glossário → limpeza (*inpainting*) → *typesetting* em PT-BR → revisão visual → upload em lote no Blossom (`kind: 35002`).
