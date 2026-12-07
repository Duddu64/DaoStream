# Guia de Build de Release Android — DaoStream

## 1. Gerar chave de assinatura de produção (uma única vez)

```bash
keytool -genkey -v -keystore android/app/daostream-release.jks \
  -keyalg RSA -keysize 2048 -validity 10000 -alias daostream
```

> **Nunca** faça commit do arquivo `.jks` nem de `android/key.properties` (ambos já estão no `.gitignore`).

## 2. Criar `android/key.properties`

Crie o arquivo `android/key.properties` com:

```properties
storePassword=SUA_SENHA_STORE
keyPassword=SUA_SENHA_CHAVE
keyAlias=daostream
storeFile=daostream-release.jks
```

Sem `android/key.properties`, o Gradle faz fallback automático para assinatura de debug para facilitar testes locais.

## 3. Gerar APK ou App Bundle (AAB) de produção

### App Bundle para Google Play (`.aab`)
```bash
flutter build appbundle --release \
  --dart-define=DAOSTREAM_ENV=prod \
  --obfuscate --split-debug-info=build/debug-info
```

### APK direto para distribuição / sideload (`.apk`)
```bash
flutter build apk --release \
  --dart-define=DAOSTREAM_ENV=prod
```

### Variáveis `--dart-define` opcionais
- `DAOSTREAM_ENV=prod|staging|dev`
- `DAOSTREAM_RELAYS=wss://relay.daostream.org,wss://relay.damus.io,wss://nos.lol`
- `DAOSTREAM_BLOSSOM_SERVERS=https://blossom.primal.net`
