# DaoStream Gateway (Cloudflare Workers + D1 — 100% Gratuito, sem cartão)

Backend serverless unificado para:
1. **Chaves rotacionadas do catálogo cifrado (`AES-256-GCM`)** — impede que clientes NOSTR de terceiros leiam o catálogo curado publicado nos relays públicos;
2. **Planos & Remoção de Anúncios (`free` / `plus` / `pro`)** vinculados ao `npub` via NIP-98 (`kind: 27235`);
3. **Anúncios nativos & afiliados** não-intrusivos (`feed_inline` e `reader_chapter_end`);
4. **Webhook de pagamento** pronto para Pix (Mercado Pago / Asaas), Stripe ou Bitcoin Lightning.

---

## Deploy em 5 minutos (Plano Free, sem cartão)

```bash
cd cloudflare-worker

# 1) Login gratuito na Cloudflare
npx wrangler login

# 2) Criar o banco SQLite D1 gratuito
npx wrangler d1 create daostream-gateway-db
# Copie o `database_id` retornado para o arquivo wrangler.toml

# 3) Criar as tabelas no D1
npx wrangler d1 execute daostream-gateway-db --remote --file=./schema.sql

# 4) Gerar uma chave AES-256 (32 bytes em base64) e cadastrar como Secret
# Exemplo em Node.js:
#   node -e "console.log(JSON.stringify({'2026-12': require('crypto').randomBytes(32).toString('base64')}))"
npx wrangler secret put CATALOG_KEYS_JSON
npx wrangler secret put PAYMENT_WEBHOOK_SECRET

# 5) Publicar o Worker!
npx wrangler deploy
```

Você receberá uma URL pública HTTPS permanente (ex.: `https://daostream-gateway.<seu-usuario>.workers.dev`).

## Conectar o app Flutter ao Gateway

O app já vem apontado por padrão para `https://daostream-gateway.dao-do-stream.workers.dev` em `lib/core/config/app_config.dart`. Para sobrescrever em PowerShell (na pasta `daostream`):

```powershell
flutter run --dart-define=APP_ENV=prod --dart-define=GATEWAY_API_URL=https://daostream-gateway.dao-do-stream.workers.dev
```

## Validar testes criptográficos, Mercado Pago & Anúncios/Admin do Worker

```powershell
node test_nip98.mjs
node test_mercadopago.mjs
node test_ads_and_admin.mjs
```

## Ativar Afiliado Contextual Amazon + Painel Admin no app (NIP-98)

1. Aplique a migração do schema (cria `ad_metrics_daily` e `gateway_settings`):
   ```powershell
   npx wrangler d1 execute daostream-gateway-db --remote --file=./schema.sql
   ```
2. Autorize sua `pubkey` hex (64 caracteres) como administradora e (opcional) já defina sua tag Amazon Associados:
   ```powershell
   npx wrangler secret put ADMIN_PUBKEYS
   npx wrangler secret put AFFILIATE_AMAZON_TAG
   npx wrangler deploy
   ```
3. Abra o app DaoStream logado com essa conta → **Configurações → Painel Admin — Anúncios & Afiliados** para criar/pausar campanhas, trocar sua tag Amazon e ver **Assinantes ativos, Impressões, Cliques e CTR (30d)** sem precisar rodar SQL!

## Conectar Mercado Pago (Pix + Cartão BR) — Checkout Pro + Webhook oficial

1. No painel **Mercado Pago Developers** (`Suas integrações → Criar aplicação → Pagamentos online / Checkout Pro`), copie o **Access Token** de produção (começa com `APP_USR-...`).
2. Na aba **Webhooks** da sua aplicação no Mercado Pago:
   - URL de produção: `https://daostream-gateway.dao-do-stream.workers.dev/v1/webhooks/mercadopago`
   - Eventos: marque **`Pagamentos` (`payment`)**.
   - Salve e copie a **Assinatura secreta** (`x-signature`).
3. Cadastre os dois secrets no Worker e publique:

```powershell
npx wrangler secret put MP_ACCESS_TOKEN
npx wrangler secret put MP_WEBHOOK_SECRET
npx wrangler deploy
```

Pronto! Quando um usuário clicar em **Assinar Plus/Pro** no app, o Worker cria a preferência Checkout Pro com Pix e Cartão, vinculada ao `pubkey` NOSTR via `external_reference`, valida o HMAC `x-signature` no webhook, confirma o pagamento em `/v1/payments/{id}` e libera o plano sem anúncios automaticamente no D1 (estendendo dias restantes em caso de renovação antecipada).

## Cadastrar um anúncio nativo / afiliado no D1

> No PowerShell do Windows, mantenha o `--command` em **uma única linha** (quebras de linha dentro de aspas fazem o `npx.cmd` cortar o argumento):

```powershell
npx wrangler d1 execute daostream-gateway-db --remote --command="INSERT OR REPLACE INTO native_ads (id, placement, title, subtitle, cta_label, target_url, sponsor_name, badge_text, priority, active, created_at) VALUES ('amz-vol1', 'reader_chapter_end', 'Colecione o mangá físico!', 'Apoie o autor comprando o Volume 1 oficial na Amazon.', 'Ver oferta', 'https://www.amazon.com.br/', 'Amazon Afiliados', 'Afiliado', 10, 1, datetime('now'));"
```

## Ativar DaoStream Plus (Sem Anúncios) para um usuário (teste ou webhook)

```bash
curl -X POST https://daostream-gateway.<seu-usuario>.workers.dev/v1/webhooks/payment \
  -H "Content-Type: application/json" \
  -H "X-Webhook-Secret: SEU_SEGREDO" \
  -d '{"pubkey_hex":"npub19pvd0tusdvc6wxpgyplzcyh2gg6nkzsm9cxty0r20mlxqklh6e6svn25nv","tier":"plus","duration_days":30,"provider":"pix"}'
```
