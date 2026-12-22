/// Documentos legais e políticas oficiais do DaoStream versionados para aceite
/// e exibição offline dentro do aplicativo.
enum LegalDocumentType {
  termsOfUse('Termos de Uso'),
  privacyPolicy('Privacidade (LGPD)'),
  communityGuidelines('Diretrizes & Vídeos'),
  dmcaPolicy('Direitos Autorais (DMCA)');

  final String label;
  const LegalDocumentType(this.label);
}

class LegalSection {
  final String title;
  final String body;

  const LegalSection({required this.title, required this.body});
}

class LegalDocument {
  final LegalDocumentType type;
  final String version;
  final String updatedAtLabel;
  final List<LegalSection> sections;

  const LegalDocument({
    required this.type,
    required this.version,
    required this.updatedAtLabel,
    required this.sections,
  });

  String toPlainText() {
    final buf = StringBuffer()
      ..writeln('${type.label} — DaoStream (v$version)')
      ..writeln('Atualizado em: $updatedAtLabel')
      ..writeln('');
    for (final s in sections) {
      buf
        ..writeln(s.title)
        ..writeln(s.body)
        ..writeln('');
    }
    return buf.toString().trimRight();
  }
}

abstract final class LegalPolicies {
  static const String currentVersion = '2026-12.1';
  static const String updatedAtLabel = '22/12/2026';
  static const String contactEmail = 'contato@daostream.app';
  static const String issuesUrl = 'https://github.com/Duddu64/DaoStream/issues';

  static const List<LegalDocument> all = <LegalDocument>[
    LegalDocument(
      type: LegalDocumentType.termsOfUse,
      version: currentVersion,
      updatedAtLabel: updatedAtLabel,
      sections: <LegalSection>[
        LegalSection(
          title: '1. Cliente NOSTR Descentralizado',
          body:
              'O DaoStream é um leitor de mangás/webtoons e rede social aberta sobre o protocolo NOSTR. '
              'Suas chaves privadas (nsec) ficam exclusivamente no cofre seguro do seu dispositivo e nunca são enviadas aos nossos servidores.',
        ),
        LegalSection(
          title: '2. Responsabilidade pelo Conteúdo',
          body:
              'Cada usuário é integralmente responsável pelos textos, imagens, vídeos, comentários e temas assinados pela sua chave NOSTR, '
              'declarando respeitar a legislação vigente e as Diretrizes da Comunidade.',
        ),
        LegalSection(
          title: '3. Planos, Anúncios e Zaps',
          body:
              'A leitura e os downloads offline são ilimitados em todos os planos. O plano Gratuito exibe anúncios nativos e links de afiliados discretos; '
              'os planos Plus e Pro removem todos os anúncios e liberam recursos extras de personalização. '
              'Zaps (NIP-57) vão 100% diretamente para a carteira Lightning do criador destinatário.',
        ),
        LegalSection(
          title: '4. Disponibilidade e Alterações',
          body:
              'Relays públicos e servidores Blossom são independentes e podem oscilar. '
              'Mudanças materiais nestes termos serão versionadas e notificadas no aplicativo.',
        ),
      ],
    ),
    LegalDocument(
      type: LegalDocumentType.privacyPolicy,
      version: currentVersion,
      updatedAtLabel: updatedAtLabel,
      sections: <LegalSection>[
        LegalSection(
          title: '1. Dados Locais no Dispositivo (Privacy-First)',
          body:
              'Chaves privadas (nsec), cache SQLite, downloads offline, temas e preferências permanecem no seu aparelho. '
              'Mensagens diretas (NIP-17/44) e progresso de leitura (NIP-78) são cifrados de ponta a ponta antes do envio.',
        ),
        LegalSection(
          title: '2. Dados Mínimos no Gateway (LGPD)',
          body:
              'O Gateway DaoStream valida apenas sua chave pública (pubkey) via NIP-98 para consultar assinatura (free/plus/pro) e entregar chaves do catálogo. '
              'Dados de pagamento ficam exclusivamente no provedor financeiro (ex.: Mercado Pago).',
        ),
        LegalSection(
          title: '3. Métricas de Anúncios & SDK Android (Somente Contas Gratuitas)',
          body:
              'Anúncios nativos contabilizam apenas totais diários agregados sem IP ou pubkey. '
              'Quando um SDK de anúncios Android (ex.: Start.io) estiver ativo no Gateway, ele só é inicializado para contas Gratuitas '
              'após o seu consentimento (usando o ID de Publicidade Android / AAID). '
              'Para assinantes Plus/Pro, o SDK não é inicializado.',
        ),
        LegalSection(
          title: '4. Direitos do Titular (LGPD)',
          body:
              'Para solicitar confirmação, acesso ou exclusão de registros vinculados à sua pubkey no Gateway, '
              'entre em contato por $contactEmail ou $issuesUrl.',
        ),
      ],
    ),
    LegalDocument(
      type: LegalDocumentType.communityGuidelines,
      version: currentVersion,
      updatedAtLabel: updatedAtLabel,
      sections: <LegalSection>[
        LegalSection(
          title: '1. Tolerância Zero',
          body:
              'É estritamente proibido publicar conteúdo ilegal, exploração ou abuso infantil (CSAM), ameaças, assédio, '
              'exposição de dados privados (doxxing), golpes/phishing ou distribuição de malware.',
        ),
        LegalSection(
          title: '2. Spoilers e Conteúdo 18+ (NSFW)',
          body:
              'Use a marcação de Spoiler (NIP-36) ao comentar capítulos recentes. '
              'Conteúdo adulto/NSFW exige marcação explícita e é restrito a maiores de 18 anos (desativado por padrão).',
        ),
        LegalSection(
          title: '3. Regras para Fotos e Vídeos (Blossom / NIP-71)',
          body:
              'Formatos aceitos: JPEG, PNG, WebP, GIF, MP4 (H.264) e WebM. '
              'Vídeos curtos em servidores públicos seguem o limite padrão de até 25 MB / 60s. '
              'Publique apenas mídia própria, licenciada ou permitida por lei.',
        ),
        LegalSection(
          title: '4. Moderação na Sua Mão',
          body:
              'Use o menu de cada post para Denunciar por categoria (NIP-56 kind 1984), silenciar autores ou adicionar palavras silenciadas (NIP-51 kind 10000).',
        ),
      ],
    ),
    LegalDocument(
      type: LegalDocumentType.dmcaPolicy,
      version: currentVersion,
      updatedAtLabel: updatedAtLabel,
      sections: <LegalSection>[
        LegalSection(
          title: '1. Respeito aos Criadores e Fontes Plugáveis',
          body:
              'O DaoStream incentiva o apoio direto a autores (Zaps e links de edições físicas/oficiais) e permite desativar fontes de terceiros em Configurações.',
        ),
        LegalSection(
          title: '2. Como Notificar Remoção (DMCA)',
          body:
              'Titulares de direitos podem enviar notificação para $contactEmail ou $issuesUrl informando a obra, '
              'o identificador do evento (event_id / nevent / naddr) ou URL exata e dados de contato.',
        ),
        LegalSection(
          title: '3. Escopo de Remoção',
          body:
              'Conteúdos sob nosso controle (Gateway D1, catálogo curado e relay dedicado) são removidos após validação. '
              'Para eventos replicados em relays públicos de terceiros, notifique também o operador do respectivo relay.',
        ),
      ],
    ),
  ];

  static LegalDocument byType(LegalDocumentType type) =>
      all.firstWhere((doc) => doc.type == type);
}
