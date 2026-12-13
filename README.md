# Cocoplayer

Свой плеер визуальных новелл для iPhone: библиотека игр, запуск KiriKiri-игр (NEKOPARA) и,
позже, Ren'Py (DDLC). Игры качаются отдельно, приложение — отдельно: движок не хранит
чужой контент.

## Движок

[KiriKit](https://github.com/OWCramer/KiriKit) (MPL-2.0): ядро krkr2, Metal-композитор,
E-mote (спрайты NEKOPARA), архивы NEKO WORKs (`neko` / `eliF`), CxDec и KiriKiri Z (Hx).
Ren'Py (DDLC) — из [Shiori](https://github.com/OWCramer/shiori) (MPL-2.0), вторым этапом.

Движок собирается как `ShioriKrkr.xcframework` (device + simulator) и приложение
открывает его через `dlopen` при старте игры.

## Что уже есть

- `App/` — SwiftUI-оболочка: библиотека из `Documents/Games`, карточки игр, экран игры
  на Metal, тач-ввод и лог `logs/engine.log` рядом с игрой.
- `catalog.json` — каталог новелл (`id`, `title`, `engine`, `size_bytes`, `entry`, `exe`,
  `folder`, `tags`, `notes`; `download`/`sha256` — задел под загрузку из приложения).
- `.github/workflows/build.yml` — один прогон: движок → неподписанный IPA.
  Артефакты: `ShioriKrkr-xcframework` и `Cocoplayer-unsigned-ipa` (30 дней).

## Установка на iPhone

1. GitHub → Actions → `build` → последний удачный прогон.
2. Скачать артефакт `Cocoplayer-unsigned-ipa`, распаковать, взять `.ipa`.
3. Подписать [Sideloadly](https://sideloadly.io) или AltStore своим Apple ID.
4. Бесплатный Apple ID: подпись живёт 7 дней, потом переподписать. Нужен iOS 18+.

## Как добавить игру

1. «Файлы» → «На iPhone» → «Cocoplayer» → «Games» → папка игры целиком.
2. NEKOPARA Vol. 1: `data.xp3`, `emote.xp3`, `voice.xp3`, `evimage.xp3`, `patch.xp3`,
   `adultsonly.xp3` (~1.87 ГБ).
3. В этой копии (репак ARMENIAC) `patch.xp3` уже русский: диалоги и интерфейс переведены,
   голоса остаются японскими. Менять ничего не нужно. Если попадётся японская версия —
   заменить `patch.xp3` файлом из русификатора.
4. Вернуться в приложение и нажать «Обновить».

При первом запуске плеер кладёт в папку игры `default.ttf` — без него движок падает с
«could not find any font». Взят из самой игры (`Gen Jyuu GothicX Medium`, начертание
NEKOPARA; лицензия Apache 2.0, текст — `App/Resources/LICENSE-Apache-2.0.txt`).

Без компьютера папку можно закинуть через iMazing / Apple Devices (File Sharing) или
iCloud Drive.

## Управление в игре

- тап — клик ( advance );
- два пальца, тап — правая кнопка (меню);
- свайп вниз двумя пальцами — бэклог;
- свайп вправо двумя пальцами — скип (Ctrl), следующий тап отпускает;
- два пальца, удержание — выход из игры.

## Сборка

Всё делает GitHub Actions на macOS-раннере; локальный Mac не нужен. Локально:

```sh
xcodegen generate
xcodebuild -project Cocoplayer.xcodeproj -scheme Cocoplayer \
  -sdk iphoneos -destination 'generic/platform=iOS' \
  CODE_SIGNING_ALLOWED=NO build
```

`KIRIKIT_REVISION` в `build.yml` и `revision` пакета в `project.yml` должны совпадать:
движок и Swift-часть KiriKit собираются из одного коммита.

## Лицензия

MPL-2.0, см. [LICENSE](LICENSE). KiriKit и Shiori — MPL-2.0; CatSystemKit — MIT;
GARbro (база схем CxDec) — MIT. Игры и русификаторы в репозиторий не входят.
