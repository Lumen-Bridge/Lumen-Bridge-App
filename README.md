# Lumen Bridge App

Релизы и установщики Lumen Bridge. Исходники приложения — в
[Lumen-Bridge-CB](https://github.com/Lumen-Bridge/Lumen-Bridge-CB), relay — в
[Lumen-Bridge-Relay](https://github.com/Lumen-Bridge/Lumen-Bridge-Relay).

## Что публикуется

| Файл | Платформа |
|---|---|
| `lumen-bridge-<версия>.apk` | Android, подписанный форк |
| `lm-chat-universal.apk` | Android, официальная upstream-сборка без изменений |
| `lumen-bridge-setup-<версия>.exe` | Windows, установщик Inno Setup |
| `lumen-bridge-windows-x64.zip` | Windows, portable-сборка |
| `lumen-bridge-<версия>-linux-x64.tar.gz` | Linux x64 |
| `SHA256SUMS`, `SHA256SUMS-fork`, `update.json` | контрольные суммы и манифест обновлений |

## Установка

- **Android.** Скачайте APK из [Releases](https://github.com/Lumen-Bridge/Lumen-Bridge-App/releases)
  и установите поверх старой версии. Пакет остаётся `app.lmchat`, подпись
  сохраняется, данные и история не теряются.
- **Windows.** Запустите `lumen-bridge-setup-<версия>.exe` или распакуйте
  portable zip.
- **Linux.** Распакуйте архив и запустите `lm_chat`.

## Как выпустить релиз

1. В CB обновите версию и заметки:

   ```bash
   python3 tools/release_version.py bump --base 2.5.0 --type F --area C --number 4
   # отредактируйте release-notes/v2.5.0-FC4.md
   git add -A && git commit -m "Release v2.5.0-FC4"
   git tag v2.5.0-FC4 && git push origin main --tags
   ```

2. Запустите сборку здесь:

   ```bash
   gh workflow run release.yml \
     -R Lumen-Bridge/Lumen-Bridge-App \
     -f tag=v2.5.0-FC4
   ```

   Либо создайте такой же тег в этом репозитории — workflow запустится сам.

3. Workflow соберёт Android, Windows и Linux из тега CB, посчитает суммы и
   опубликует GitHub Release.

## Секреты

Android-подпись хранится в секретах этого репозитория:

| Секрет | Значение |
|---|---|
| `ANDROID_KEYSTORE_BASE64` | release-keystore в base64 |
| `ANDROID_KEYSTORE_PASSWORD` | пароль хранилища |
| `ANDROID_KEY_ALIAS` | `colibri` |
| `ANDROID_KEY_PASSWORD` | пароль ключа |

Без них job `Android` завершится ошибкой: неподписанный APK не публикуется.
Windows-установщик собирается без подписи Authenticode; для автоматического
обновления Windows нужен сертификат и отдельная настройка.
