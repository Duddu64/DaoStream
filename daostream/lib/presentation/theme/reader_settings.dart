/// Configurações avançadas de leitura inspiradas no **Kotatsu**:
/// filtros de cor (`ColorFilter.matrix`), margem Webtoon, economia de dados,
/// auto-scroll e barra discreta persistente.
class ReaderColorSettings {
  /// Ajuste de brilho (-0.4 a +0.4). `0.0` = neutro.
  final double brightness;

  /// Ajuste de contraste (0.6 a 1.6). `1.0` = neutro.
  final double contrast;

  /// Converte a página para escala de cinza.
  final bool grayscale;

  /// Inverte cores (ótimo para mangás P&B em ambientes escuros).
  final bool invertColors;

  /// Aplica tom sépia quente para reduzir fadiga ocular.
  final bool sepia;

  const ReaderColorSettings({
    this.brightness = 0.0,
    this.contrast = 1.0,
    this.grayscale = false,
    this.invertColors = false,
    this.sepia = false,
  });

  bool get isIdentity =>
      brightness.abs() < 0.005 &&
      (contrast - 1.0).abs() < 0.005 &&
      !grayscale &&
      !invertColors &&
      !sepia;

  ReaderColorSettings copyWith({
    double? brightness,
    double? contrast,
    bool? grayscale,
    bool? invertColors,
    bool? sepia,
  }) {
    return ReaderColorSettings(
      brightness: (brightness ?? this.brightness).clamp(-0.4, 0.4),
      contrast: (contrast ?? this.contrast).clamp(0.6, 1.6),
      grayscale: grayscale ?? this.grayscale,
      invertColors: invertColors ?? this.invertColors,
      sepia: sepia ?? this.sepia,
    );
  }

  /// Gera matriz 4x5 (20 floats) para `ColorFilter.matrix(...)`, ou `null` se
  /// nenhum filtro estiver ativo (zero custo de GPU).
  List<double>? buildColorMatrix() {
    if (isIdentity) return null;

    var m = _identityMatrix();

    if (grayscale) {
      m = _multiplyColorMatrices(_grayscaleMatrix, m);
    }
    if (sepia) {
      m = _multiplyColorMatrices(_sepiaMatrix, m);
    }
    if (invertColors) {
      m = _multiplyColorMatrices(_invertMatrix, m);
    }
    if ((contrast - 1.0).abs() >= 0.005 || brightness.abs() >= 0.005) {
      final c = contrast;
      final t = (1.0 - c) * 128.0 + brightness * 255.0;
      final bc = <double>[
        c, 0, 0, 0, t,
        0, c, 0, 0, t,
        0, 0, c, 0, t,
        0, 0, 0, 1, 0,
      ];
      m = _multiplyColorMatrices(bc, m);
    }
    return m;
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'brightness': brightness,
    'contrast': contrast,
    'grayscale': grayscale,
    'invertColors': invertColors,
    'sepia': sepia,
  };

  static ReaderColorSettings fromJson(Map<String, dynamic> json) {
    final b = json['brightness'];
    final c = json['contrast'];
    return ReaderColorSettings(
      brightness: b is num ? b.toDouble().clamp(-0.4, 0.4) : 0.0,
      contrast: c is num ? c.toDouble().clamp(0.6, 1.6) : 1.0,
      grayscale: json['grayscale'] == true,
      invertColors: json['invertColors'] == true,
      sepia: json['sepia'] == true,
    );
  }

  static List<double> _identityMatrix() => <double>[
    1, 0, 0, 0, 0,
    0, 1, 0, 0, 0,
    0, 0, 1, 0, 0,
    0, 0, 0, 1, 0,
  ];

  static const List<double> _grayscaleMatrix = <double>[
    0.2126, 0.7152, 0.0722, 0, 0,
    0.2126, 0.7152, 0.0722, 0, 0,
    0.2126, 0.7152, 0.0722, 0, 0,
    0, 0, 0, 1, 0,
  ];

  static const List<double> _sepiaMatrix = <double>[
    0.393, 0.769, 0.189, 0, 0,
    0.349, 0.686, 0.168, 0, 0,
    0.272, 0.534, 0.131, 0, 0,
    0, 0, 0, 1, 0,
  ];

  static const List<double> _invertMatrix = <double>[
    -1, 0, 0, 0, 255,
    0, -1, 0, 0, 255,
    0, 0, -1, 0, 255,
    0, 0, 0, 1, 0,
  ];

  static List<double> _multiplyColorMatrices(List<double> a, List<double> b) {
    final out = List<double>.filled(20, 0.0);
    for (var row = 0; row < 4; row++) {
      final r = row * 5;
      for (var col = 0; col < 4; col++) {
        out[r + col] =
            a[r + 0] * b[0 + col] +
            a[r + 1] * b[5 + col] +
            a[r + 2] * b[10 + col] +
            a[r + 3] * b[15 + col];
      }
      out[r + 4] =
          a[r + 0] * b[4] +
          a[r + 1] * b[9] +
          a[r + 2] * b[14] +
          a[r + 3] * b[19] +
          a[r + 4];
    }
    return out;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReaderColorSettings &&
          brightness == other.brightness &&
          contrast == other.contrast &&
          grayscale == other.grayscale &&
          invertColors == other.invertColors &&
          sepia == other.sepia;

  @override
  int get hashCode =>
      Object.hash(brightness, contrast, grayscale, invertColors, sepia);
}

/// Modo de ajuste de escala das páginas no Leitor Mobile Pro.
enum ReaderScaleMode {
  fitScreen('Ajustar à tela'),
  fitWidth('Ajustar à largura'),
  fitHeight('Ajustar à altura'),
  stretch('Preencher');

  final String label;
  const ReaderScaleMode(this.label);

  static ReaderScaleMode fromName(String? raw) {
    for (final value in ReaderScaleMode.values) {
      if (value.name == raw) return value;
    }
    return ReaderScaleMode.fitScreen;
  }
}

/// Trava de orientação da tela exclusiva do Leitor Mobile Pro.
enum ReaderOrientationMode {
  auto('Automático'),
  portrait('Retrato'),
  landscape('Paisagem');

  final String label;
  const ReaderOrientationMode(this.label);

  static ReaderOrientationMode fromName(String? raw) {
    for (final value in ReaderOrientationMode.values) {
      if (value.name == raw) return value;
    }
    return ReaderOrientationMode.auto;
  }
}

class ReaderExtraPreferences {
  /// Margem lateral proporcional no modo Webtoon (0.0 a 0.24 = até 24% cada lado).
  final double webtoonSidePadding;

  /// Economia de dados (usa `data-saver` em fontes como MangaDex).
  final bool dataSaver;

  /// Exibe pílula discreta com página/capítulo mesmo quando o HUD está recolhido.
  final bool showPersistentFooter;

  /// Multiplicador de velocidade do Auto-Scroll no modo Webtoon (0.5x a 3.0x).
  final double autoScrollSpeed;

  /// Oculta barra de status e navegação do sistema (tela cheia imersiva) quando o HUD fecha.
  final bool immersiveFullscreen;

  /// Mantém a tela do celular ligada enquanto o leitor estiver aberto.
  final bool keepScreenOn;

  /// Permite virar páginas/rolar usando os botões físicos de Volume (+/-) no Android.
  final bool volumeKeysNavigation;

  /// Trava opcional de orientação no leitor (Automático / Retrato / Paisagem).
  final ReaderOrientationMode orientationMode;

  /// Habilita gesto vertical na borda esquerda para ajustar o brilho da janela.
  final bool brightnessEdgeGesture;

  /// Habilita transição contínua ao puxar no fim do capítulo para o próximo.
  final bool pullToNextChapter;

  /// Ajuste de escala das páginas nos modos horizontais e página dupla.
  final ReaderScaleMode scaleMode;

  /// Filtros de cor e conforto visual.
  final ReaderColorSettings colorSettings;

  const ReaderExtraPreferences({
    this.webtoonSidePadding = 0.0,
    this.dataSaver = false,
    this.showPersistentFooter = true,
    this.autoScrollSpeed = 1.0,
    this.immersiveFullscreen = true,
    this.keepScreenOn = true,
    this.volumeKeysNavigation = true,
    this.orientationMode = ReaderOrientationMode.auto,
    this.brightnessEdgeGesture = true,
    this.pullToNextChapter = true,
    this.scaleMode = ReaderScaleMode.fitScreen,
    this.colorSettings = const ReaderColorSettings(),
  });

  ReaderExtraPreferences copyWith({
    double? webtoonSidePadding,
    bool? dataSaver,
    bool? showPersistentFooter,
    double? autoScrollSpeed,
    bool? immersiveFullscreen,
    bool? keepScreenOn,
    bool? volumeKeysNavigation,
    ReaderOrientationMode? orientationMode,
    bool? brightnessEdgeGesture,
    bool? pullToNextChapter,
    ReaderScaleMode? scaleMode,
    ReaderColorSettings? colorSettings,
  }) {
    return ReaderExtraPreferences(
      webtoonSidePadding: (webtoonSidePadding ?? this.webtoonSidePadding)
          .clamp(0.0, 0.24),
      dataSaver: dataSaver ?? this.dataSaver,
      showPersistentFooter: showPersistentFooter ?? this.showPersistentFooter,
      autoScrollSpeed: (autoScrollSpeed ?? this.autoScrollSpeed).clamp(
        0.5,
        3.0,
      ),
      immersiveFullscreen: immersiveFullscreen ?? this.immersiveFullscreen,
      keepScreenOn: keepScreenOn ?? this.keepScreenOn,
      volumeKeysNavigation: volumeKeysNavigation ?? this.volumeKeysNavigation,
      orientationMode: orientationMode ?? this.orientationMode,
      brightnessEdgeGesture:
          brightnessEdgeGesture ?? this.brightnessEdgeGesture,
      pullToNextChapter: pullToNextChapter ?? this.pullToNextChapter,
      scaleMode: scaleMode ?? this.scaleMode,
      colorSettings: colorSettings ?? this.colorSettings,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'webtoonSidePadding': webtoonSidePadding,
    'dataSaver': dataSaver,
    'showPersistentFooter': showPersistentFooter,
    'autoScrollSpeed': autoScrollSpeed,
    'immersiveFullscreen': immersiveFullscreen,
    'keepScreenOn': keepScreenOn,
    'volumeKeysNavigation': volumeKeysNavigation,
    'orientationMode': orientationMode.name,
    'brightnessEdgeGesture': brightnessEdgeGesture,
    'pullToNextChapter': pullToNextChapter,
    'scaleMode': scaleMode.name,
    'colorSettings': colorSettings.toJson(),
  };

  static ReaderExtraPreferences fromJson(Map<String, dynamic> json) {
    final pad = json['webtoonSidePadding'];
    final speed = json['autoScrollSpeed'];
    final rawColor = json['colorSettings'];
    return ReaderExtraPreferences(
      webtoonSidePadding: pad is num ? pad.toDouble().clamp(0.0, 0.24) : 0.0,
      dataSaver: json['dataSaver'] == true,
      showPersistentFooter: json['showPersistentFooter'] != false,
      autoScrollSpeed: speed is num ? speed.toDouble().clamp(0.5, 3.0) : 1.0,
      immersiveFullscreen: json['immersiveFullscreen'] != false,
      keepScreenOn: json['keepScreenOn'] != false,
      volumeKeysNavigation: json['volumeKeysNavigation'] != false,
      orientationMode: ReaderOrientationMode.fromName(
        json['orientationMode'] as String?,
      ),
      brightnessEdgeGesture: json['brightnessEdgeGesture'] != false,
      pullToNextChapter: json['pullToNextChapter'] != false,
      scaleMode: ReaderScaleMode.fromName(json['scaleMode'] as String?),
      colorSettings: rawColor is Map<String, dynamic>
          ? ReaderColorSettings.fromJson(rawColor)
          : const ReaderColorSettings(),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReaderExtraPreferences &&
          webtoonSidePadding == other.webtoonSidePadding &&
          dataSaver == other.dataSaver &&
          showPersistentFooter == other.showPersistentFooter &&
          autoScrollSpeed == other.autoScrollSpeed &&
          immersiveFullscreen == other.immersiveFullscreen &&
          keepScreenOn == other.keepScreenOn &&
          volumeKeysNavigation == other.volumeKeysNavigation &&
          orientationMode == other.orientationMode &&
          brightnessEdgeGesture == other.brightnessEdgeGesture &&
          pullToNextChapter == other.pullToNextChapter &&
          scaleMode == other.scaleMode &&
          colorSettings == other.colorSettings;

  @override
  int get hashCode => Object.hash(
    webtoonSidePadding,
    dataSaver,
    showPersistentFooter,
    autoScrollSpeed,
    immersiveFullscreen,
    keepScreenOn,
    volumeKeysNavigation,
    orientationMode,
    brightnessEdgeGesture,
    pullToNextChapter,
    scaleMode,
    colorSettings,
  );
}
