# DaoStream Curated Relay (`strfry`)

Relay NOSTR próprio e curado para reduzir spam, suportar kinds customizados (`35001–35003`) e oferecer controle de moderação / takedown DMCA.

## Subir localmente com Docker

```bash
cd relay
docker compose up -d
```

O relay fica disponível em `ws://localhost:7777` (em produção, exponha via TLS/WSS com Caddy ou Nginx, ex.: `wss://relay.daostream.app`).

## Conectar o app Flutter ao seu relay

```bash
flutter run \
  --dart-define=APP_ENV=prod \
  --dart-define=NOSTR_RELAYS=wss://relay.daostream.app,wss://relay.damus.io,wss://nos.lol
```

## Moderação & Takedown DMCA
Crie/edite dentro de `relay/policy/`:
- `blocked_pubkeys.txt` — 1 pubkey hex por linha (spam/abuso).
- `blocked_coords.txt` — 1 coordenada `kind:pubkey:d` por linha (ex.: `35002:<pubkey>:<cap_d>` para remoções DMCA).
