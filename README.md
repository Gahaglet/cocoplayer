# Cocoplayer

Свой плеер визуальных новелл для iPhone: каталог игр, загрузка с нашего GitHub, запуск на нативном движке.

## Статус

- [x] Репозиторий, каталог, CI
- [ ] Сборка движка KiriKiri (`ShioriKrkr.xcframework`) в GitHub Actions
- [ ] Приложение-оболочка: библиотека + экран игры
- [ ] Каталог в приложении (тянет `catalog.json` из этого репозитория)
- [ ] Nekopara Vol. 1
- [ ] DDLC (Ren'Py)

## На чём стоит

Движок — [KiriKit](https://github.com/OWCramer/KiriKit) (MPL-2.0): ядро krkr2, Metal-композитор,
E-mote плеер (анимированные спрайты Nekopara) и чтение защищённых XP3 через схемы GARbro.
Для Ren'Py (DDLC) — движок из [Shiori](https://github.com/OWCramer/shiori) (MPL-2.0).

Игры в репозиторий не кладутся: каталог хранит только метаданные и ссылки на релизы.

## Сборка

Всё на macOS-раннере GitHub Actions, локальный Mac не нужен.

1. `engine` — собирает FFmpeg и `ShioriKrkr.xcframework` (артефакт).
2. `app` — собирает приложение с этим фреймворком в неподписанный IPA (артефакт).

Подпись — на телефоне: Sideloadly/AltStore со своим Apple ID, либо платный дев-аккаунт на год.

## Каталог

`catalog.json` в корне. Поля: `id`, `title`, `engine` (`kirikiri` / `renpy`), `year`, `size_bytes`,
`entry`, `exe`, `download`, `sha256`, `tags`, `notes`.

## Лицензия

Код оболочки — MPL-2.0. Всё, что взято из KiriKit и Shiori, остаётся под MPL-2.0, изменения в их
файлах открыты здесь же.
