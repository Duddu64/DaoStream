# DaoStream Curated Relay (`strfry` + `Caddy`)

Relay NOSTR próprio e curado para reduzir spam, suportar kinds customizados (`35001–35004`, incluindo a Loja Comunitária de Temas `daostream.theme.v1`) e oferecer controle de moderação / takedown DMCA.

## Deploy Gratuito 24/7 na Oracle Cloud Always Free + DuckDNS

### 1. Criar a VM gratuita na Oracle Cloud
- **Compute → Instances → Create Instance**
- **Image:** `Canonical Ubuntu 24.04` (ou `22.04`)
- **Shape:** `VM.Standard.A1.Flex` (Ampere ARM — até 4 OCPU / 24 GB RAM Always Free; se der "Out of capacity", use `VM.Standard.E2.1.Micro` AMD Always Free — funciona perfeitamente)
- **Networking:** marque **Assign a public IPv4 address**
- **SSH Keys:** clique em **Save Private Key** (`.key`)

### 2. Liberar portas 80 e 443 na Oracle Cloud (obrigatório para TLS/WSS)
- Na página da instância, clique em **Subnet → Default Security List → Ingress Rules → Add Ingress Rules**:
  - Source CIDR: `0.0.0.0/0` | Protocol: `TCP` | Destination Port Range: `80,443`

### 3. Criar domínio grátis no DuckDNS
- Acesse `https://www.duckdns.org`, faça login (ex.: GitHub) e crie um subdomínio (ex.: `daostream-relay.duckdns.org`).
- Cole o **Public IPv4** da sua VM Oracle e clique em **update ip**.

### 4. Subir o `strfry` + `Caddy` (HTTPS/WSS automático) via SSH
Conecte na VM (`ssh -i sua-chave.key ubuntu@<IP_PUBLICO>`) e rode:

```bash
# 1) Liberar portas 80/443 no firewall interno do Ubuntu na Oracle
sudo iptables -I INPUT 6 -m state --state NEW -p tcp --dport 80 -j ACCEPT
sudo iptables -I INPUT 6 -m state --state NEW -p tcp --dport 443 -j ACCEPT
sudo netfilter-persistent save || true

# 2) Instalar Docker + Compose
curl -fsSL https://get.docker.com | sudo sh
sudo usermod -aG docker $USER
newgrp docker

# 3) Clonar o repositório e subir o relay com TLS automático
git clone https://github.com/Duddu64/DaoStream.git
cd DaoStream/daostream/relay
cp .env.example .env
nano .env   # troque RELAY_DOMAIN pelo seu subdomínio DuckDNS

docker compose up -d --build
docker compose logs -f caddy strfry
```

### 5. Testar se o relay está no ar (NIP-11)
```bash
curl -H "Accept: application/nostr+json" https://<seu-subdominio>.duckdns.org
```
Se retornar o JSON com `"name": "DaoStream Curated Relay"`, seu relay está 100% online em `wss://<seu-subdominio>.duckdns.org`!

## Conectar o app Flutter ao seu relay

```bash
# Modo híbrido (seu relay privado em 1º lugar + fallback público)
flutter run \
  --dart-define=APP_ENV=prod \
  --dart-define=NOSTR_RELAYS=wss://<seu-subdominio>.duckdns.org,wss://relay.primal.net,wss://nos.lol

# Build 100% sem fontes de terceiros (somente NOSTR/Blossom + links oficiais)
flutter build apk --release \
  --dart-define=APP_ENV=prod \
  --dart-define=ENABLE_THIRD_PARTY_SOURCES=false
```

## Moderação & Takedown DMCA
Crie/edite dentro de `relay/policy/`:
- `blocked_pubkeys.txt` — 1 pubkey hex por linha (spam/abuso).
- `blocked_coords.txt` — 1 coordenada `kind:pubkey:d` por linha (ex.: `35002:<pubkey>:<cap_d>` para remoções DMCA).
