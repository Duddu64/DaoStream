# Política de Privacidade (LGPD) — DaoStream

**Versão:** `2026-12.1`  
**Última atualização:** 22 de dezembro de 2026  
**Contato de privacidade:** `contato@daostream.app` • https://github.com/Duddu64/DaoStream/issues

O DaoStream foi projetado com arquitetura **Privacy-First** (privacidade por padrão), em conformidade com a Lei Geral de Proteção de Dados (**LGPD — Lei nº 13.709/2018**).

## 1. Dados que ficam apenas no seu dispositivo
- **Chave privada (`nsec`):** armazenada apenas no armazenamento criptografado local (`Android Keystore` / `flutter_secure_storage`). Nunca é enviada aos nossos servidores.
- **Cache SQLite, downloads offline, temas e preferências:** permanecem localmente no seu aparelho e podem ser apagados a qualquer momento em *Configurações → Limpar cache*.
- **Mensagens Diretas (NIP-17/NIP-44) e Progresso de Leitura (NIP-78):** criptografados de ponta a ponta no dispositivo antes de sair para os relays.

## 2. Dados mínimos tratados pelo Gateway DaoStream (Cloudflare Workers + D1)
- **Autenticação sem senha (NIP-98):** apenas sua chave pública (`pubkey`) é validada criptograficamente para consultar seu plano (`free`/`plus`/`pro`) e entregar chaves de catálogo.
- **Assinaturas:** armazenamos somente `pubkey_hex`, `tier`, data de expiração e ID do evento de pagamento para manter seu benefício sem anúncios. Dados bancários ou de cartão ficam exclusivamente no provedor de pagamento (ex.: Mercado Pago).
- **Métricas de anúncios nativos (`ad_metrics_daily`):** contabilizam apenas totais diários agregados de impressões e cliques por campanha — **sem armazenar IP, ID de dispositivo, cookies de rastreamento ou `pubkey`**.
- **SDK de Anúncios no Android (Start.io / parceiros — apenas contas Gratuitas após aceite):** caso o provedor de SDK esteja habilitado no Gateway para contas Gratuitas e você tenha aceitado esta Política, o SDK de anúncios pode utilizar o **ID de Publicidade do Android (AAID)** e informações técnicas básicas do dispositivo para exibir banners ou vídeos premiados voluntários. Para **assinantes Plus/Pro** ou antes do seu consentimento, o SDK **não é inicializado** (zero coleta).

## 3. Conteúdo público em Relays NOSTR e Blossom
Ao publicar eventos públicos (posts, comentários, reviews, perfis `kind: 0`, temas ou mídia em servidores Blossom públicos), esses dados tornam-se públicos na rede NOSTR e podem ser indexados por relays de terceiros fora do controle do DaoStream.

## 4. Seus Direitos (LGPD)
Você pode solicitar confirmação, acesso ou exclusão dos registros vinculados à sua `pubkey` no nosso banco D1 pelo canal `contato@daostream.app` ou via solicitação assinada pela sua chave NOSTR.
