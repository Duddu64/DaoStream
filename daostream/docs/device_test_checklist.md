# Checklist de Validação em Aparelho Real — DaoStream (M0 / v0.2.0)

Use este roteiro de 15 verificações no celular Android após instalar o APK assinado com a keystore oficial (`CN=DaoStream`).

## 1. Instalação & Auto-Update (Assinatura)
- [ ] **1. Instalação limpa da base assinada:** instalar o APK assinado (`v0.1.1` ou `v0.2.0`) e confirmar que abre sem crash com o ícone e splash do DaoStream.
- [ ] **2. Checagem de versão em Configurações:** ir em `Perfil → engrenagem (Configurações) → Atualizações do App`, confirmar versão exibida (`v0.2.0`) e tocar em **Verificar atualizações**.
- [ ] **3. Auto-update por cima (quando sair próxima tag):** confirmar que o banner `Nova versão vX.Y.Z disponível!` aparece no topo, baixa com progresso em MB, valida `SHA-256` e instala **por cima** sem perder login, biblioteca nem downloads.

## 2. Catálogo Curado & Capítulos Bilíngues
- [ ] **4. Catálogo ao vivo (`wss://relay.primal.net`):** abrir **Explorar**, confirmar que as obras do Bot Curador aparecem com o selo azul de verificação e que o filtro **Curado** funciona em 1 toque.
- [ ] **5. Agrupamento bilíngue:** abrir uma obra com `PT-BR` e `EN`, confirmar que os capítulos não duplicam na lista, os chips `Todos / PT-BR / EN` filtram corretamente e as pílulas abrem o idioma escolhido.

## 3. Leitor estilo Kotatsu & Resolvedor MangaDex
- [ ] **6. Leitura ao vivo via MangaDex:** abrir um capítulo sem `imeta` de uma obra com `mangadex:<uuid>`, confirmar que o spinner `"Buscando páginas..."` resolve e carrega as imagens direto no leitor nativo.
- [ ] **7. Modos de leitura & zoom:** alternar entre `Vertical (Webtoon)`, `Horizontal (Mangá RTL)` e `Página Dupla (RTL)` em modo paisagem; testar duplo-toque para zoom e zonas de toque.
- [ ] **8. Filtros de cor & Auto-Scroll:** ativar **Inverter cores** / **Sépia** / **Brilho** nas configurações do leitor; iniciar e pausar **Auto-Scroll** no modo Webtoon e verificar que o toque/arraste pausa automaticamente.
- [ ] **9. Navegação no leitor:** testar **Lista de capítulos** no topo, seletor de idioma `PT-BR / EN` e confirmar que próximo/anterior permanece no mesmo idioma.

## 4. Download Offline de Capítulos
- [ ] **10. Download individual e em lote:** baixar 1 capítulo e testar **Baixar tudo**; acompanhar a fila em `Biblioteca → ícone Downloads offline` (com badge de contagem).
- [ ] **11. Leitura em Modo Avião:** ativar **Modo Avião**, abrir `Downloads Offline` e ler o capítulo baixado do começo ao fim (confirmar `Offline (Local)` nas configurações do leitor e zero erros de rede).
- [ ] **12. Retomada de progresso & remoção:** fechar e reabrir o app, confirmar retomada na página correta em `Continuar leitura` e testar remoção de um capítulo baixado (liberando espaço).

## 5. Theme Factory & Loja Comunitária NOSTR (`kind: 35004`)
- [ ] **13. Estúdio & Wallpaper otimizado:** aplicar **Phantom Spirit** (arte Gengar), trocar cor secundária e pacote de ícones, ajustar escurecimento/opacidade e verificar rolagem fluida no Feed/Explorar sem travamentos (e fundo sólido preservado dentro do `ReaderScreen`).
- [ ] **14. Publicar & Aplicar tema na Loja Comunidade:** com conta NOSTR conectada, publicar um tema na aba **Loja Comunidade** (testando inclusive um wallpaper da galeria enviado ao Blossom) e aplicar um tema comunitário em 1 toque.

## 6. Identidade NOSTR & Social
- [ ] **15. Identidade, Feed & DMs:** criar ou importar conta (ou conectar via Amber NIP-55 / Bunker NIP-46), publicar um post no Feed via botão `+` central, curtir/comentar e enviar uma DM NIP-17.
