# CamerasApp

iOS-приложение (`CamerasApp`) для просмотра камер 3D-принтера Bambu Lab A1, домофонов и локальной CCTV-камеры, вместе со всеми серверными демонами и скриптами.

## Структура репозитория

- `ios/` — Xcode-проект (`CamerasApp.xcodeproj`) на SwiftUI:
  - `Services/AppConfig.swift` — конфигурация камер (потоки и снимки)
  - `Views/ContentView.swift` — плеер MJPEG/HLS потоков и снимков
- `server/` — серверные Python-сервисы и скрипты:
  - `bambu_streamer.py` — подключение к камере Bambu Lab A1 по TLS (порт `6000`), отдача MJPEG (`/bambu/stream.mjpg`) и кадра (`/bambu/frame.jpg`) на HTTP-порту `18095`
  - `router_api.py` — главный HTTP API шлюза (`127.0.0.1:8088`), включая `/api/cctv/snapshot` и мониторинг локальной сети
  - `cctv_manager.py`, `cctv_ai_recorder.py`, `honor_cctv_manager.py` — управление локальной камерой (телефон по ADB/HTTP), AI-детекция и запись архива
  - `sync_letai.py` — периодическое обновление токенов HLS-потоков домофонов.

## Как приложение обращается к серверу

Nginx на `https://router.iloveputinnnn.ru` проксирует:
- `https://router.iloveputinnnn.ru/bambu/stream.mjpg` и `frame.jpg` → `http://127.0.0.1:18095/` (`bambu_streamer.py`)
- `https://router.iloveputinnnn.ru/api/cctv/snapshot` → `http://127.0.0.1:8088/api/cctv/snapshot` (`router_api.py`)
- Домофоны используют HLS-потоки (`index.m3u8?token=...`), токены для которых обновляются через `sync_letai.py`.

> Примечание: реальные токены домофона, пароли шлюза и access code принтера в данном репозитории заменены на плейсхолдеры (`YOUR_...`).
