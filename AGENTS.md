# AGENTS.md

Подробное руководство по репозиторию `kaset-lite` для человека и локальной нейросети-разработчика.
Читай этот файл целиком перед изменениями. Здесь описано не только «что где лежит», но и как
данные проходят через приложение, какие инварианты нельзя ломать и как проверять результат.

---

## 1. Что это за проект

`kaset-lite` — форк открытого macOS-приложения **Kaset** (`sozercan/kaset`): нативного клиента
YouTube Music и обычного YouTube на Swift 6 + SwiftUI. Оригинальный репозиторий остаётся в
`origin`; форк ведёт собственную ветку `main` с оптимизациями памяти, переработанным
YouTube-плеером и расширенным YouTube-интерфейсом.

- Deployment target: **macOS 15.4**; часть эффектов (Liquid Glass) включается на macOS 26+.
- Язык: Swift 6, строгая конкурентность (`StrictConcurrency`), SwiftUI, AppKit там, где нужен
  доступ к окнам/WebKit/меню.
- Зависимости: **Sparkle** (обновления) — единственная внешняя зависимость. Новые зависимости
  добавлять только с явного разрешения.
- Точка входа: `Sources/Kaset/KasetApp.swift` (`@main`), жизненный цикл окна — `AppDelegate.swift`.
- Приложение собирается как SwiftPM-пакет (`Package.swift`) и упаковывается в `Kaset.app`.

### 1.1. Главные особенности форка (по сравнению с upstream)

1. **Экономия памяти YouTube-плеера.**
   - Видео грузится через `https://www.youtube.com/embed/<id>` (а не полную watch-страницу):
     это резко уменьшает WebContent-процесс и убирает service-worker.
   - Качество по умолчанию ограничено `hd720` (URL-параметр `vq=hd720`); `auto` снимает
     ограничение. Для 1080p/1440p/2160p работает сторож памяти, который периодически
     перезагружает страницу на той же позиции (см. §10.5).
   - `CredentialStore` хранит cookies/восстановление сессии в файлах Application Support,
     а не в Keychain (ad-hoc подпись даёт нестабильную identity, из-за чего Keychain
     спрашивал пароль при каждом запуске).
2. **Полноценный клиент YouTube** (ветка `.video`, переключатель источника внизу сайдбара):
   главная с чипами категорий, карточки с каналом/просмотрами/датой, меню действий,
   очередь, страница канала с вкладками и полной догрузкой видео, плейлисты, поиск, Shorts,
   подписки, история, комментарии, Ask Gemini.
3. **Плеер YouTube:** нижняя панель, плавающее окно (PiP-режим), полноэкранный режим,
   управление с клавиатуры (Space, F, стрелки), авто-скрытие контролов, превью кадра при
   наведении на прогресс-бар, очередь, настройки качества/субтитров/скорости.
4. **Компактный сайдбар:** кнопка сворачивания больше не убирает панель целиком, а оставляет
   узкий рельс с иконками и аватаром (64–88 pt), текст и заголовки разделов скрываются.
5. **Плавность списков:** убраны анимации появления строк/обложек при прокрутке, меню действий
   на карточке — лёгкий `Button` + `.popover` вместо SwiftUI `Menu` на каждой карточке.

---

## 2. Быстрые команды

Рабочая папка: корень репозитория (`~/Доки/Code/kaset-lite`). Xcode установлен в
`/Applications/Xcode.app`; для сборки из терминала:

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
```

### 2.1. Сборка и тесты

```bash
# debug-сборка приложения
swift build -c debug --arch arm64 --product Kaset

# полный набор unit-тестов (последовательно, как в CI; UI-тесты пропускаем)
swift test -c debug --skip KasetUITests --no-parallel

# точечный запуск тестов
swift test -c debug --filter YouTubeParserTests
swift test -c debug --filter 'YouTubeChannelViewModelTests|YouTubePlayerBarTests'

# только проверка парности локализаций (после любых правок строк)
swift test -c debug --filter LocalizationCatalogParityTests
```

- `KasetUITests` — отдельный Xcode-проект `KasetUITests.xcodeproj`; обычный `swift test` его не
  запускает. UI-тесты открывают окно и забирают экран — запускать только по просьбе человека.
- Полный прогон занимает ~2 минуты. Если процесс завис или был прерван, проверь, не остался ли
  старый `Kaset`/тестовый процесс: тесты используют общие `UserDefaults`/SQLite, параллельный
  запуск может ложно падать. `--no-parallel` обязателен для полного набора.

### 2.2. Release-сборка и упаковка `Kaset.app` (ручной путь этого форка)

`Scripts/build-app.sh` не всегда подходит для ad-hoc сборки форка; ранее использовался такой
ручной цикл (`.build/out` — каталог SwiftPM-сборки этого репозитория):

```bash
cd ~/Доки/Code/kaset-lite
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
SDK_VERSION=$(xcrun --sdk macosx --show-sdk-version)

swift build -c release --arch arm64 --product Kaset \
  -Xswiftc -emit-const-values \
  -Xswiftc -Xfrontend -Xswiftc -const-gather-protocols-file \
  -Xswiftc -Xfrontend -Xswiftc "$PWD/Scripts/app-intents-const-protocols.json" \
  -Xlinker -platform_version -Xlinker macos -Xlinker 15.4 -Xlinker "$SDK_VERSION"

APP="$PWD/.build/app/Kaset.app"
cp .build/out/Products/Release/Kaset "$APP/Contents/MacOS/Kaset"
install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/Kaset" 2>/dev/null || true
codesign --force --sign - --entitlements Kaset.entitlements "$APP"
codesign --verify --deep --strict "$APP"
```

Важно при изменении локализации: SwiftPM/Xcode runtime читает `.lproj/Localizable.strings`.
В собранном `.build/app/Kaset.app` лежат **две** копии ресурсов:
`Contents/Resources/<lang>.lproj/` и
`Contents/Resources/Kaset_Kaset.bundle/Contents/Resources/<lang>.lproj/`.
После правки `Sources/Kaset/Resources/ru.lproj/Localizable.strings` (и других языков) обнови
обе копии перед запуском, иначе новые строки отобразятся английскими ключами:

```bash
for l in ru en; do
  cp "Sources/Kaset/Resources/$l.lproj/Localizable.strings" \
     "$APP/Contents/Resources/$l.lproj/Localizable.strings"
  cp "Sources/Kaset/Resources/$l.lproj/Localizable.strings" \
     "$APP/Contents/Resources/Kaset_Kaset.bundle/Contents/Resources/$l.lproj/Localizable.strings"
done
```

Запуск собранного приложения: `open -n "$APP"`; открыть видео по URL-схеме:
`open -a "$APP" "kaset://open?url=https%3A%2F%2Fwww.youtube.com%2Fwatch%3Fv%3DVIDEO_ID"`.
Перед заменой бинарника старый процесс нужно закрыть (`pkill -x Kaset`), иначе запустится
старая копия.

Логи: `log show --predicate 'process == "Kaset"' --last 2m --style compact`.
Приложение в песочнице: `Logger` `.info/.debug` не всегда попадают в `log show`, запись в
жёстко заданный `/tmp/...` блокируется. Для одноразовых трасс используй `NSTemporaryDirectory()`
и читай из контейнера; убирай трассировку перед коммитом.

### 2.3. Линт и форматирование

```bash
swiftlint --strict
swiftformat .
```

CI фиксирует версию SwiftFormat (см. `.github/workflows/lint.yml`); не переписывай чужие файлы
другой версией. `.swiftformat` настроен на `--self insert`: в статических методах вызывай
`Self.method()`, в экземплярных — явно `self.property`.

### 2.4. Git в этом форке

- Коммиты — **по-русски**, тема ≤ 55 символов, тело — короткие пункты ≤ 120 символов.
- Одна задача — один осмысленный коммит; перед коммитом смотри `git status` и `git diff --check`.
- `origin` указывает на форк `Nikiba/kaset`, `upstream` — на `sozercan/kaset`; форковые
  изменения пушить в `origin`, в upstream — только по явному указанию.

---

## 3. Структура репозитория

```
Package.swift                 SwiftPM-манифест: targets Kaset, APIExplorer, MusicStream, YouTubeAskCore
Sources/
  Kaset/
    KasetApp.swift            @main; создаёт AppDelegate, AppServices, MainWindow
    AppDelegate.swift         окна, закрытие/повторное открытие, фоновая музыка
    AppServices.swift         сборка и связывание всех сервисов
    KasetCommands.swift       меню приложения и горячие клавиши
    Models/                   модели данных (Song, Playlist, YouTubeVideo, YouTubeChannel…)
    Models/YouTube/           отдельные модели YouTube-режима
    Services/
      API/                    InnerTube-клиенты и кэш (YTMusicClient, YouTubeClient, APICache)
      API/Parsers/            парсеры YouTube Music
      API/Parsers/YouTube/    парсеры обычного YouTube
      Auth/                   AuthService, AccountService, фазы сессии, границы аккаунта
      WebKit/                 WebKitManager, AuthCookieJar, CookieArchive, CredentialStore
      Player/                 PlayerService (музыка), YouTubePlayerService (видео), очередь, NowPlaying
      Library/                мутации библиотеки и оптимистичные оверлеи
      Audio/                  эквалайзер, ProcessTap, BiquadFilter
      AI/                     команды Command Bar, FoundationModels
      AppIntents/             Shortcuts/Siri/Spotlight
      Notification/           уведомления о треках
      Scrobbling/             Last.fm
      Scripting/              AppleScript-команды
    ViewModels/               вью-модели музыки и CommandBar/Library/Search
    ViewModels/YouTube/       YouTubeHomeViewModel, YouTubeChannelViewModel, YouTubeWatchViewModel и др.
    Views/                    SwiftUI-экраны
    Views/YouTube/            все экраны и компоненты YouTube-режима
    Views/DeepColor/          адаптивная цветовая тема по обложке/видео
    Views/SharedViews/        общие строки сайдбара, LikeButton, контекстные меню и т.п.
    Resources/                Localizable.xcstrings, *.lproj, Assets.xcassets, Kaset.sdef
  APIExplorer/                CLI для исследования InnerTube-ответов
  MusicStream/                JS-решатели для аудио-потоков
  YouTubeAskCore/             Foundation-only парсинг/санитизация Ask Gemini
Tests/
  KasetTests/                 unit-тесты (Swift Testing), Helpers/, Fixtures/
  YouTubeAskCoreTests/        тесты изолированного Ask-ядра
Scripts/                      сборка, подпись, comment_lint.py, app-intents-const-protocols.json
docs/                         подробная документация и ADR (docs/adr/)
```

### 3.1. Ключевые файлы, которые стоит знать

| Файл | Назначение |
|---|---|
| `KasetApp.swift` | `@main`, сцена, окружение (`AppServices`) |
| `AppDelegate.swift` | `NSApplicationDelegate`, удержание окна при закрытии, фоновая музыка |
| `AppServices.swift` | Composition root: создаёт сервисы и связывает колбэки |
| `Views/MainWindow.swift` | Главное окно, `NavigationSplitView`, сайдбар, команда-бар, оверлеи |
| `Views/MainWindowModel.swift` | `@Observable` состояние окна: маршруты, страницы, sheet, навигация |
| `Views/SettingsView*.swift` + `Services/SettingsManager.swift` | Настройки (`UserDefaults`, `@Observable`) |
| `Services/WebKit/WebKitManager.swift` | Персистентный `WKWebsiteDataStore`, cookie-jar, конфигурации WebView |
| `Services/Auth/AuthService.swift` | Фаза/состояние входа, login/sign-out/guest, границы аккаунта |
| `Services/API/YouTubeClient.swift` | InnerTube-запросы обычного YouTube |
| `Services/API/YTMusicClient.swift` | InnerTube-запросы YouTube Music |
| `Services/Player/PlayerService.swift` | Фасад музыки: состояние, очередь, play/pause/seek |
| `Services/Player/YouTubePlayerService.swift` | Фасад видео: текущее видео, поверхность, очередь, качество |
| `Views/YouTube/YouTubeContentView.swift` | Корень YouTube-режима, `NavigationStack`, обработка watch/pop-in |
| `Views/YouTube/YouTubeViewModelStore.swift` | Долгоживущие вью-модели и `navigationPath` YouTube |
| `Views/YouTube/YouTubeWatchView.swift` | Страница просмотра, WebView-поверхность, контролы |
| `Views/YouTube/YouTubePlayerBar.swift` | Нижняя панель YouTube-плеера и меню |
| `Views/YouTube/YouTubeChannelView.swift` | Страница канала: шапка, вкладки, сетки, пагинация |
| `Services/API/Parsers/YouTube/YouTubeChannelParser.swift` | Разбор канала, вкладок, плейлистов, постов, continuation |
| `Services/WebKit/CredentialStore.swift` | Хранилище архива cookies (в этом форке — файлы) |

---

## 4. Архитектурные принципы

1. **`@Observable` + `@MainActor`.** Сервисы и вью-модели — `@MainActor @Observable final class`.
   UI читает их через `@Environment`, вью-модели создаются в `MainWindowModel`/`YouTubeViewModelStore`
   и переживают перерисовки.
2. **Протоколы для тестируемости.** `YTMusicClientProtocol`, `YouTubeClientProtocol`,
   `WebKitManagerProtocol`, `PlayerServiceProtocol` и др. определены в `Services/Protocols.swift`
   и `Services/YouTubeProtocols.swift`. Вью-модели принимают протокол, а не конкретный класс;
   тесты подставляют `MockYouTubeClient` / `MockYTMusicClient`.
3. **Два независимых контентных опыта.**
   - `.music` (по умолчанию) — YouTube Music: `PlayerService`, `SingletonPlayerWebView`,
     `YTMusicClient`, модели `Song/Album/Artist/Playlist`.
   - `.video` — обычный YouTube: `YouTubePlayerService`, `YouTubeWatchWebView`, `YouTubeClient`,
     модели `YouTubeVideo/YouTubeChannel/YouTubePlaylist`.
   Опыты не смешивают модели и плееры. Общие только инфраструктура: авторизация, cookies,
   настройки, кэш, картинки, `PlaybackArbiter`, медиа-клавиши, Now Playing.
4. **API вместо DOM.** Данные (ленты, поиск, метаданные, каналы, плейлисты, комментарии,
   действия) получаем через InnerTube-клиенты. WebView используется только для DRM-воспроизведения
   и входа; из watch-страницы читаются только сигналы плеера (состояние, время, качество,
   субтитры, storyboards).
5. **Swift Concurrency.** `async/await`, `Task`, `.task`; не `DispatchQueue`, не `print`.
   Долгие операции не блокируют MainActor; декодирование/парсинг тяжёлых ответов в
   `Task.detached`, если это уже принято в соседнем коде.
6. **Один аудиоисточник.** `PlaybackArbiter` ставит на паузу музыку при старте видео и видео при
   старте музыки; медиа-клавиши идут тому источнику, который играл последним.
7. **Не ломать существующие сигнатуры без нужды.** Новые поля моделей делай с дефолтными
   значениями, чтобы не переписывать все вызовы и фикстуры.
8. **Нет force unwrap** в новом коде (`!`), нет `try!`, нет `print()`.
9. **Комментарии в коде.** Политика upstream: новые комментарии не добавлять, а durable-причины
   класть в ADR/документацию. В этом форке допускаются короткие пояснения только там, где без них
   ломается понимание неочевидного обхода; не превращать код в дневник.

---

## 5. Запуск, сервисы и жизненный цикл

### 5.1. `KasetApp` и `AppDelegate`

- `KasetApp` создаёт `AppServices` (composition root) и `MainWindowModel`, передаёт окружение
  во все окна.
- `AppDelegate`:
  - не даёт приложению завершиться при закрытии главного окна, если играет фоновая музыка:
    окно скрывается, playback продолжает жить в singleton WebView;
  - обрабатывает повторное открытие по иконке в Dock;
  - открывает URL-схему `kaset://` (см. `URLHandler`): `kaset://play?v=ID` — музыка,
    `kaset://open?url=...` — YouTube-ссылка/видео.
- Полноэкранный видео-плеер/плавающее окно живут в отдельных `NSWindow`/`NSPanel`
  (`YouTubeVideoWindowController`, `VideoWindowController`), а не в иерархии главного окна.

### 5.2. `AppServices` — что где создаётся

`Sources/Kaset/AppServices.swift` — единственное место, где собираются зависимости:

- `auth = AuthService()`, `player = PlayerService()`, `youtubePlayer = YouTubePlayerService(webKitManager: .shared)`.
- `client` — `YTMusicClient` или `MockUITestYTMusicClient` в UI-test режиме;
  `youtubeClient` — `YouTubeClient` или `MockUITestYouTubeClient`.
- `accounts = AccountService(...)` — аккаунты Google, переключение бренд-аккаунтов, scope.
- `arbiter = PlaybackArbiter(playerService: player, youtubePlayerService: youtubePlayer)`.
- `syncedLyrics`, `notifications`, `tracklist`, `scrobbling`, `podcasts`, `updater`.
- `wire()`:
  - привязывает `SingletonPlayerWebView.shared` к `PlayerService`;
  - настраивает `player.transport.resolveAudio` на `YTMusicClient.audioStream` (нативное аудио),
    `reportPlay`, качество/кроссфейд;
  - подключает YouTube-клиент/плеер, медиа-клавиши, обработчики смены аккаунта/сессии.
- Вся логика смены аккаунта/выхода/гостевого режима проходит через `AuthService`, `AccountService`
  и `SessionLifecycle`; при смене аккаунта кэши/плееры/вью-модели должны сброситься.

### 5.3. Главное окно

`MainWindow.swift`:

- `ZStack` с `NavigationSplitView`:
  - sidebar: `Sidebar` (музыка) или `YouTubeSidebar` (видео) + `SidebarFooterView` (переключатель
    источника `SourceToggleView`).
  - detail: `MusicDetail` или `YouTubeContentView`.
  - справа выезжает `sidePanel` (очередь/тексты песен музыки) и `FullScreenPlayerView`.
- `NavigationSplitView(columnVisibility:)` + `.detailOnly` → компактный сайдбар:
  `isSidebarCompact` переключается в `.onChange`, видимость возвращается в `.all`, ширина
  меняется с 200/220/300 на 64/72/88. В компактном режиме `.sidebarIsCompact` сообщает
  `KasetSidebarRow`, `SidebarProfileLabel`, `SourceToggleView` скрыть текст; `CollapsibleSidebarSection`
  не рисует заголовки и всегда показывает строки.
- Глобальные оверлеи: Command Bar (`⌘K`), `AccountErrorToast`, sheet логина/What's New.
- `MainWindowModel` хранит `musicRoute`, `videoRoute`, `navigationPath` YouTube, `pages` (кэш
  вью-моделей музыки), `selectedItem`, флаги CommandBar/поиска, `services`.

---

## 6. Авторизация, cookies и WebKit

### 6.1. `WebKitManager`

- Владеет персистентным `WKWebsiteDataStore` (общий для Music/YouTube WebView) и cookie-jar.
- `AuthCookieJar` восстанавливает/бэкапит/очищает auth-cookies через одно состояние
  (`restoring`, `settled`, `login`, `clearing`).
- `CookieArchive` решает, восстанавливать ли сессию, с учётом restore-policy и tombstone
  выхода. `CredentialStore` абстрагирует хранилище.

### 6.2. `CredentialStore` в этом форке

- Upstream использовал Keychain; в форке `.live` — файловое хранилище:
  `Application Support/Kaset/cookies.dat`, `cookies.dat.restore-policy`, права `0600`;
  tombstone хранится в `UserDefaults` (`authCookieBackupInvalidated…`).
- Причина: ad-hoc подпись меняет Keychain identity, и macOS просит пароль при каждом запуске.
- В debug/test есть `CredentialStore.inMemory()` и отдельные ключи tombstone; не смешивай
  debug- и release-хранилища.

### 6.3. `AuthService` и `AccountService`

- `AuthPhase`: `initializing`, `restoreUnavailable`, `cleanupRequired`, `signedOut`, `signingIn`,
  `signedIn`. `AuthState` проецирует фазу для UI.
- Ключевой cookie: `__Secure-3PAPISID` (и связанные SAPISID/SSID); наличие валидного набора =
  `loggedIn`. `hasPersonalAccount` отличает гостя/бренд-аккаунт от личного.
- Вход: `startLogin()` открывает `LoginSheet` с WebKit; `prepareLogin()`/`completeLoginIfReady()`/
  `cancelLoginIfNeeded()` управляют одной попыткой; durable-состояние меняется только после
  `commitLogin()`.
- `AccountService` получает список аккаунтов, хранит `currentAccount`, `verifiedAccountId`,
  `currentAccountScopeID`, `currentBrandId`; переключение аккаунта публикует новую identity.
- `SessionLifecycle` (views) и обработчики `AuthService.setAccountBoundaryHandlers` очищают
  кэши, останавливают/перезапускают вью-модели при смене сессии. Не храни персональные данные
  в логах/фикстурах: только фиктивные `ivanov.ivan`/`Иванов Иван`.

### 6.4. Guest/восстановление

- `AuthService.enterGuestMode()`/`exitGuestMode()` переключают публичный доступ без личных
  коллекций.
- При недоступном восстановлении cookies показывается `SignInRequiredView` с кнопкой повтора;
  ошибки 401/403 от API → `YTMusicError.authExpired` → `sessionExpired()`.

---

## 7. API-слой и кэш

### 7.1. `APICache`

- Актёр/кэш ответов InnerTube с TTL (см. `Services/API/APICache.swift`). Ключи YouTube
  префиксуются `yt:`, чтобы инвалидация/сброс музыки не задевал видео-ответы.
- При смене аккаунта/выходе кэш очищается (см. `clearResponseCaches()` в Auth/Session).
- Для свежести используй `forceRefresh: true` в методах клиента.

### 7.2. `YTMusicClient` (`.music`)

- `https://music.youtube.com`, `WEB_REMIX`, `SAPISIDHASH` (см. `InnerTubeSupport`), браузерные
  заголовки, `key=` не обязателен.
- Основные методы: `getHome()`, `getExplore()`, `search`, `getLibraryContent()`,
  `getLibraryPlaylists()`, `getLikedSongs()`, `getPlaylist(id:)`, `getPlaylistAllTracks`,
  `getArtist(id:)`, `getLyrics`, `rateSong`, `subscribeToArtist`, `subscribeToPlaylist`,
  `deletePlaylist`, `getAddToPlaylistOptions`, `addSongToPlaylist`, `createPlaylist`,
  `audioStream` (нативное аудио), `playReport`, `getAccountsList` и др.
- Парсеры лежат в `Services/API/Parsers/` (HomeResponseParser, SearchResponseParser,
  LibraryContentParser, PlaylistParser, ArtistParser, LyricsParser, …). Парсеры — статические
  enum/структуры с чистыми функциями; рекурсивный поиск по JSON — `ResponseTreeSearch`.

### 7.3. `YouTubeClient` (`.video`)

- `https://www.youtube.com`, `WEB`, тот же `SAPISIDHASH`, свои `Origin/Referer/X-Origin`.
- Основные поверхности:
  - `getHomeBundle()` / `getHomeFeed()` — рекомендации, чипы, полки (`FEwhat_to_watch`);
  - `getHomeTopicFeed(continuation:forceRefresh:)` — лента категории (чипа);
  - `getFeed(.subscriptions/.history/...)`, `getFeedContinuation(continuation:)`;
  - `search(query:filter:)` — видео/каналы/плейлисты (`EgIQAQ==`, `EgIQAg==`, `EgIQAw==`);
  - `getWatchNext(videoId:)` / `getWatchPage(videoId:)` — метаданные, related, каналы,
    комментарии, Ask-bootstrap;
  - `getChannel(channelId:)`, `getChannelTab(channelId:params:)`,
    `getChannelTabContinuation(continuation:)` — канал (см. §9.4);
  - `getPlaylist(playlistId:)`, `getDestinationFeed(_:)`, `getShorts()`,
    `getSubscribedChannels()`, `getHistory()`, `getUserPlaylists()`;
  - для «Чистки»: `getSubscribedChannelsPage(continuation:)` (`FEchannels`),
    `getHistoryPage(continuation:)` (`FEhistory` через `YouTubeHistoryParser`),
    `getPlaylistPage(playlistId:continuation:)` (`VLLL` + continuation);
  - мутации: `rateVideo`, `setSubscribed`, `setWatchLater`, `addVideoToPlaylist`,
    `sendFeedback(token:)`, `getComments`, `postComment`, `performCommentAction`;
  - Ask: `loadAskConversation`, `continueAskConversation` (отдельный строгий транспорт).
- Расхождения с музыкальным клиентом намеренные (см. docs/youtube.md): страница-источник,
  имя WEB-клиента, отдельные модели/парсеры.

### 7.4. Парсеры YouTube (`Services/API/Parsers/YouTube/`)

- `YouTubeItemParser` — единый разбор видео из разных поколений рендереров:
  `videoRenderer`, `gridVideoRenderer`, `videoCardRenderer`, `lockupViewModel`,
  `richItemRenderer`; извлекает id, заголовок, канал/id, длительность, просмотры, дату,
  бейджи, прогресс просмотра, feedback-actions.
  - Просмотры/дата в `lockupViewModel` лежат в `metadataRows` и **берутся по позиции**
    (`stats.first`, `stats.dropFirst().first`), а не по английским словам «views/ago» —
    иначе русская локаль ломается.
- `YouTubeFeedParser` — рекурсивный обход ответа, сбор видео/шортсов/плейлистов/каналов,
  `collect`, `playlists`, `continuation`, `channel` (делегирует в `YouTubeChannelParser`),
  `playlist`, `subscribedChannels`, `guide`.
- `YouTubeWatchNextParser` — `next`-ответ: метаданные, related, главы, подписка, лайки,
  комментарии-токен, Ask.
- `YouTubeCommentsParser` — комментарии/ответы (entity payloads и классические рендереры).
- `YouTubeChannelParser` — новый формат шапки `pageHeaderRenderer.content.pageHeaderViewModel`:
  баннер (`banner.imageBannerViewModel.image.sources`), аватар, metadataRows (handle,
  подписчики/видео по `accessibilityLabel` с запятой), описание, ссылки из
  `attribution.commandRuns` (редирект youtube.com/redirect?q=…), кнопки/признак подписки.
  Вкладки — `twoColumnBrowseResultsRenderer.tabs[].tabRenderer` с `endpoint.browseEndpoint.params`
  и `commandMetadata.webCommandMetadata.url` → `Kind` (`.home/.videos/.playlists/.posts`;
  shorts/live считаются `.videos`).
  `tabContent(json)` выбирает контент выбранной вкладки (richGridRenderer/sectionListRenderer)
  и собирает видео, плейлисты (`YouTubeFeedParser.playlists`), посты
  (`backstagePostRenderer`: текст, автор, дата, лайки, картинки), continuation-токен.
  `tabContinuation(json)` разбирает `continuationItems` из `onResponseReceivedActions`
  (догрузка видео/плейлистов/постов).
- `YouTubeChannelDetail` (модель): `channel`, `videos`, `tabs`, `continuation`, `bannerURL`,
  `videoCountText`, `links`, `isSubscribed`. `YouTubeChannelTab`,
  `YouTubeChannelTabContent` (видео/плейлисты/посты/continuation + `merge` с дедупликацией),
  `YouTubeChannelPost`, `YouTubeChannelLink`.

### 7.5. API Explorer

Для проверки реальных ответов перед написанием парсера:

```bash
swift run api-explorer --help
swift run api-explorer --youtube browse FEwhat_to_watch
```

Команды объявлены в `Sources/APIExplorer/CLITables.swift`. Предпочитай read-only запросы;
изменяющие аккаунт запросы — только с явного разрешения. Ответы YouTube недокументированы,
поэтому «компилируется, но возвращает пусто» — типичный симптом угаданного формата.

---

## 8. Музыкальный режим и плеер (кратко, но по делу)

- `PlayerService` — `@MainActor @Observable` фасад: `state` (`idle/loading/playing/paused/buffering/
  ended/error`), `currentTrack`, `progress`, `duration`, `playbackQueue` (`PlaybackQueue` —
  value-type очередь с identity и pre-shuffle порядком), `isPlaying`, `volume`, `playbackRate`,
  `showLyrics`, `showQueue`, `showVideo`, `pendingPlayVideoId`.
- `SingletonPlayerWebView` — единственный WebView на музыку (`music.youtube.com`), живёт вне
  SwiftUI-иерархии; `MainWindow` держит скрытый `PersistentPlayerView` 1×1, когда пользователь
  залогинен (или есть pending video), чтобы страница/роутер были готовы.
- `MusicTransport` — play/pause/seek/next/previous/load; `MusicWebSync` — обработка событий
  моста по load-token, handoff native/web, инъекция `Play Next` в Up Next YouTube Music.
- `MusicObserverScript`, `MusicRouterScript`, `MusicQueueInjectionScript`,
  `MusicMediaSessionScript`, `MusicVideoModeScript` и др. — JS, внедряемые в страницу.
  `STATE_UPDATE` валидируется по токену загрузки; прогресс/длительность берутся из `<video>`,
  а не из DOM прогресс-бара.
- Нативное аудио (AVFoundation) включено по умолчанию для подходящих треков: `MusicStream`,
  `NativeMusicPlayback`, `NativePlayReporter`, `PersistentPlaybackSession`,
  `PlaybackArbiter`. `audioStream` из `YTMusicClient` даёт AAC URL; при ошибке — fallback на
  WebKit. Детали в `docs/playback.md` и ADR-0058/0062.
- Очередь/перемешивание: `PlaybackQueue`, `SmartShuffle`, `MusicQueueLoader`,
  `MusicQueueEditor`; `PlaylistPlaybackActions` и `AlbumPlaybackActions` корректно готовят
  треки для очереди (`QueueSongMetadata` чистит артистов/альбом/обложки).
- `PlaybackArbiter` координирует музыкальный и видео-плеер; медиа-клавиши (`NowPlayingManager`,
  `RemoteMusicCommand`) идут источнику последнего воспроизведения.
- `EqualizerService`/`EqualizerAudioEngine`/`ProcessTap` — системный 6-полосный эквалайзер;
  `AirPlayPicker`/`NativeAirPlay`; `NowPlayingManager`; `NotificationService` (уведомление о
  новом треке); `ScrobblingCoordinator`/LastFM; `SyncedLyricsService` + провайдеры
  (`LRCLibProvider`, `YTMusicSyncedProvider`).
- `LibraryViewModel` + `LibraryMutationActions` + `OptimisticOverlay`: оптимистичные
  добавления/удаления в библиотеке, откат по ошибке, инвалидация кэша, reconciliation.
- Мини-плеер и полноэкранный плеер: `MiniPlayerWindowController`, `FullScreenPlayerView`,
  `PlayerBar`, `PlayerBarProgressLane` (общая полоса прогресса; умеет hover/scrub/маркеры).

### 8.1. Горячие клавиши и Command Bar

- `KasetCommands.swift`: меню `Playback` (Space — play/pause, ⌘→/⌘← — next/previous,
  ⌘↑/⌘↓ — громкость), `Navigation` (⌘1/2/3, ⌘⇧R — обновить), источник ⌘⇧Y, мини-плеер ⌘⇧M.
- `CommandBarViewModel`/`CommandExecutor`/`CommandIntentParser`/`FoundationModelsService` —
  естественно-языковые команды macOS 26+ (плейлисты, поиск, воспроизведение). `PromptBudget`,
  `MusicQueryResolver`, `IntentGrounder` ограничивают/приземляют намерения.

---

## 9. YouTube-режим: данные, экраны и навигация

### 9.1. Навигация и состояние

- `YouTubeNavigationItem`: `home`, `search`, `subscriptions`, `explore`, `shorts`,
  `likedVideos`, `watchLater`, `playlists`, `history`, `cleanup`; часть требует входа (`requiresSignIn`).
- `YouTubeViewModelStore` (`@MainActor @Observable`) создаётся в `MainWindowModel` и хранит:
  `navigationPath` (`NavigationPath`), `client`, долгоживущие вью-модели/лоадеры:
  `home`, `search`, `explore`, `shorts`, `subscriptions`, `history`, `playlists`,
  `exploreDestination` и др. `YouTubeRoute` — пункты назначения (`watch(video)`,
  `channel(channelId:)`, `playlist(playlistId:)`, ...).
- `YouTubeContentView`:
  - `NavigationStack(path: $store.navigationPath)`; корень по `selection`;
  - `youtubeNavigationDestinations(client:)` — регистрация маршрутов;
  - `youtubePagePlayerBarInset(keepsBar:)` — нижняя панель на страницах, где нет своего видео;
    на watch-странице она своя и скрывается по `showYouTubeControlsOnVideo`;
  - обрабатывает `youtubePlayer.watchRequest` (deep link/внешний запуск),
    `popInRequest`, `skipNavigationRequest`, `watchConclusion`;
  - при смене выбора сбрасывает путь; при возврате домой обновляет Continue Watching.
- `YouTubeViewModelStore.resetForAccountChange(preservingVideo:)` — при смене аккаунта
  создаёт новый store, сохраняя путь watch для активного видео (чтобы старт видео не
  срывался из-за перезагрузки WebView при смене сессии).
- Deep link: `kaset://open?url=...` → `YouTubePlayerService.WatchRequest`; `YouTubeContentView`
  вызывает `handleWatchRequest(..., replacingPath: true)` — повторное открытие того же видео
  заменяет путь, а не добавляет дубль (дубль в `NavigationStack` ранее вешал загрузку).

### 9.2. Главная YouTube

- `YouTubeHomeViewModel`:
  - `load()` получает `YouTubeHomeBundle(feed:chips:)` и строит `sections`, `videos`, `chips`;
  - `YouTubeHomeRails.continueWatching` — из истории берёт видео с `watchedPercent` 1…95,
    не Shorts/не live, до 20; недостающие просмотры/дату догружает через `getWatchNext`
    (до 8 за раз, `metadataCache` на MainActor), т.к. история YouTube их не отдаёт;
  - `YouTubeHomeRails.topics` — фоновая загрузка первых чипов (по 2 за раз,
    `topicCap = 8`); `pendingChips`/`loadTopicBatch`/`loadMoreTopicRails` догружают остальные;
  - чипы: `chips`, `selectedChipTitle`, `chipVideos`, `chipNext`, `chipLoadingState`,
    `chipCache`, `chipSeenTokens`, `selectChip(title:forceRefresh:)` (кэш + `getHomeTopicFeed`),
    `loadMoreChipVideos()` (`getFeedContinuation`), кнопка «Все» возвращает обычную главную;
  - `loadMore()` — пагинация основной ленты; `refreshContinueWatching` обновляет рельсу после
    просмотра.
- `YouTubeHomeView`: чип-бар (горизонтальные капсулы), при выбранном чипе — сетка категории
  + скелетоны/пагинация; иначе секции: Continue Watching (горизонтальный rail), полки,
  topic-секции, «Для вас» сетка. Карточки — `VideoCard`.
- `VideoCard`:
  - превью (`VideoThumbnailView`; `CachedAsyncImage` + длительность/бейдж/полоса просмотра)
    и заголовок — отдельные `NavigationLink` на `YouTubeRoute.watch(video)`;
  - название канала — отдельная `NavigationLink` на `YouTubeRoute.channel` (при наведении
    подчёркивается), не открывает видео;
  - строка метаданных: `viewCountText · publishedText`;
  - кнопка «Ещё» — `YouTubeVideoActionsMenu` (лёгкий `Button` + `.popover`; см. §9.7);
  - `onFeedback` прокидывается только для карточек, где доступны действия фидбека.
- `YouTubeVideoActionsMenu` / `YouTubeVideoActionsContent`:
  - «Добавить в очередь»: если видео уже играет — `youtubePlayer.enqueue`; если ничего не
    играет — открывает watch-маршрут (`youtubeStore.navigationPath.append(.watch(video))`);
  - «Посмотреть позже» (`client.setWatchLater(true, videoId:)`), «Добавить в плейлист»
    (`YouTubePlaylistPickerMenu` → `getUserPlaylists` + `addVideoToPlaylist`),
    «Поделиться» (`ShareContextMenu.showSharePicker`), «Скопировать ссылку»
    (`CopyLinkSharingPickerDelegate.copy` → `NSPasteboard`);
  - feedback-действия из `video.feedbackActions` (`Не интересует`, `Не рекомендовать канал`
    и т.п.), если YouTube их вернул;
  - меню-поповер намеренно не SwiftUI `Menu`: `Menu` на каждой карточке сильно тормозил
    прокрутку больших плейлистов. Правый клик (`contextMenu`) с карточек убран.

### 9.3. Поиск, подписки, история, Shorts, Explore, плейлисты

- `YouTubeSearchView`/`YouTubeSearchViewModel`: запросы `search` с фильтром
  (`YouTubeSearchFilter`), чипы видео/каналов/плейлистов, история поиска
  (`YouTubeSearchHistoryClient`, GET `/complete/search` + `ytcfg.SBOX_SETTINGS.PSUGGEST_TOKEN`),
  подсказки, пагинация.
- `YouTubeSubscriptionsView`: лента подписок (`getFeed(.subscriptions)`) + список каналов
  (`getSubscribedChannels` — `guideSubscriptionsSectionRenderer`).
- `YouTubeHistoryView`: `getFeed(.history)`.
- `YouTubeShortsView`: `getShorts()`, вертикальный пейджер; в Shorts нижняя панель остаётся
  (`keepsBar: true`).
- `YouTubeExploreView`: `getDestinationFeed(.gaming/.news/.sports/.learning/.fashion/.live)`
  (Trending `FEtrending` удалён YouTube и возвращает 400).
- `YouTubePlaylistsView` / `YouTubePlaylistDetailView`: пользовательские плейлисты
  (`getUserPlaylists`, `getPlaylist(playlistId:)`, `WL` — Watch Later, `LL` — Liked);
  сетка `YouTubeVideoGrid` (LazyVGrid `VideoCard`). `YouTubePlaylistDetailView` не имеет
  пагинации в текущей версии — `getPlaylist` отдаёт первую страницу.
- `YouTubeCleanupView`/`YouTubeCleanupViewModel` (вкладка «Cleanup», иконка `broom`):
  полный список подписок через `getSubscribedChannelsPage` (`FEchannels` с continuation,
  fallback на `guide` при пустом результате); обход истории через `getHistoryPage`
  (`YouTubeHistoryParser`: даты из заголовков `itemSectionRenderer`, перенос последней даты
  на страницы без заголовка, Shorts-локкапы с `channelId`); обход лайкнутого `LL` через
  `getPlaylistPage`. Снапшот — `YouTubeCleanupSnapshot` в
  `Application Support/Kaset/youtube-cleanup.json` (`YouTubeCleanupSnapshotFileStore`,
  привязка к `accountIdentity` аккаунта). `YouTubeCleanupAggregator` считает уникальные
  просмотренные видео на канал (`inHistory`, дедуп по `videoId`), последний просмотр и
  последний лайк. Даты лайка InnerTube не отдаёт: хранится порядок `likedOrder`, в UI —
  порядковый номер последнего лайка канала и дата просмотра этого видео из истории, если
  она есть. Повторный запуск докатывает новые страницы и останавливается на первой, где все
  видео уже известны; отмена (`cancelScan`) сохраняет частичный снапшот. Тесты:
  `YouTubeCleanupTests.swift` (парсер истории/дат, FEchannels, снапшот, вью-модель).

### 9.4. Страница канала (важно для форка)

- `YouTubeChannelView(channelId:client:)` создаёт `YouTubeChannelViewModel` и показывает:
  - баннер (`detail.bannerURL`, 170 pt, скругление), аватар, имя, строку метаданных
    `handle · subscriberCountText · videoCountText` (парсится из `accessibilityLabel`, работает
    в русской локали);
  - описание с `Show more`/`Show less` (`.lineLimit` 2 → nil; кнопка «…ещё»/«Свернуть»);
  - ссылки канала (`detail.links`, открываются `NSWorkspace.shared.open`);
  - кнопку подписки (`YouTubeWatchSubscribeButton`, состояние из `viewModel.isSubscribed`);
    кнопки «Сообщество» в шапке **нет** (её роль выполняет вкладка «Записи»);
  - вкладки (`detail.tabs`: Главная, Видео, Плейлисты, Записи) с подчёркиванием выбранной;
  - контент вкладки: видео-сетка (`LazyVGrid` + `VideoCard`), плейлисты
    (`ChannelPlaylistCard` → `YouTubeRoute.playlist`), посты (`ChannelPostCard`: автор, дата,
    текст с разворачиванием, изображения, лайки), пустые состояния и скелетоны.
- `YouTubeChannelViewModel`:
  - `load()`: `getChannel` + `getSubscribedChannels` (для начального `isSubscribed`, если
    список не пуст; иначе `detail.isSubscribed`), затем выбирает вкладку с `kind == .videos`
    (или первую) и грузит её;
  - `selectTab(_:)` кэширует содержимое вкладки в `tabCache`, игнорирует результат устаревшей
    вкладки (`selectedTab?.id`), поддерживает повтор при `.error`;
  - `loadMoreTabContent()`: `getChannelTabContinuation` → `YouTubeChannelTabContent.merge`
    (дедупликация по id), обновляет кэш;
  - `toggleSubscribed()`: оптимистично меняет флаг, при ошибке откатывает; API —
    `client.setSubscribed(_:channelId:)`.
- `YouTubeChannelParser` (см. §7.4) — критично: YouTube отдаёт новый `pageHeaderViewModel`,
  а не старые поля; `metadataRows` в русской локали могут сливать подписчиков/видео в один
  `accessibilityLabel` через запятую — парсер режет по `,`/`;`.
- Догрузка видео на вкладке: первая страница richGrid — 30 роликов + `continuationItemRenderer`;
  внизу сетки `loadMoreFooter(token)` с `ProgressView`, кнопкой «Загрузить ещё» и
  `.task(id: token) { await viewModel.loadMoreTabContent() }`. При прокрутке страница
  подгружается автоматически; кнопка — ручной fallback. Проверено на канале с 693 видео.

### 9.5. Watch-страница (просмотр видео)

- `YouTubeWatchView` — SwiftUI-оболочка: поверхность WebView (`YouTubeWatchSurfaceView` с
  `requiredLocation: .inline`), метаданные (`YouTubeWatchMetadataSection`), кнопки канала/подписки,
  лайк/дизлайк, описание, главы, комментарии, related-колонка (`YouTubeWatchRelatedColumn`),
  Ask-панель.
- `YouTubeWatchViewModel` загружает `next` (`getWatchNext`) и хранит `data`:
  `related`, `chapters`, `channel`, `isSubscribed`, `captions`, `mediaOptions`, описание.
  На `next`-ответе `YouTubeWatchPlaybackLifecycle` настраивает `player.setUpNext(data.related)`.
- `YouTubeWatchPlaybackLifecycle` — сценарий открытия ссылки (`openLink`) и привязки событий
  watch-страницы к `YouTubePlayerService`: старт/возобновление playback, подписка, метаданные,
  восстановление после смены качества/аккаунта.
- `YouTubeWatchCoordinator` — обработчик сообщений JS-моста:
  `STATE_UPDATE` → `youtubePlayer.applyPlaybackUpdate` (проверка токена/identity), `ERROR`,
  `VIDEO_ENDED` → `playerService.handleVideoEnded(videoId:eventIssuedAt:)` (может запустить
  очередь), `SEEK_RESULT`, `TOGGLE_FULLSCREEN`, `QUALITY_LEVELS`, `CAPTIONS`, `AUDIO_TRACKS` и др.
- `YouTubeWatchWebView` — WKWebView-обёртка, JS-скрипты (`YouTubeWatchScripts`,
  `YouTubeWatchObserverScript`, `YouTubeWatchCommandScripts`, `YouTubeWatchDocument`),
  `YouTubeWatchSurfaceView` монтирует WKWebView только в «своей» локации
  (`requiredLocation == currentLocation`), иначе будет чёрный кадр/гонка при переносе.

### 9.6. Нижний плеер, плавающее окно и клавиатура

- `YouTubePlayerBar` — единая панель (внизу страницы или в плавающем окне):
  - слева `YouTubePlayerBarVideoDetails` (превью/название/канал/просмотры, лайк/дизлайк,
    настройка видимых кнопок);
  - центр `YouTubePlayerBarTimelineLane` + `PlayerBarProgressLane` + транспорт
    (`YouTubePlayerBarTransportControls`: −30 c, play/pause, +30 c, громкость);
  - справа `YouTubePlayerBarOptionButtons`: полный вид, Watch Later, **Очередь** (`list.bullet`
    → `YouTubeQueuePopover`), AirPlay, субтитры, скорость, настройки видео (качество,
    аудиодорожка), PiP, float-on-top (в плавающем окне).
  - `YouTubePlayerBarControl.options` и `PlayerBarLayout.playbackOptionsWidth` управляют
    шириной/скрытием кнопок; `baseHiddenVideoDetailsBreakpoint` = 648, полный блок деталей 294,
    компактный 141, слот кнопки 34. Если добавляешь кнопку в `options`, обнови тесты
    `YouTubePlayerBarTests` (ширины/брейкпоинты).
  - `PlayerBarControl` также используется музыкой; не ломай музыкальные кнопки.
- `YouTubeQueuePopover`: список `youtubePlayer.queue` (превью, название, канал), клик —
  `playFromQueue`, кнопка удаления, «Очистить»; пустое состояние.
- `YouTubePlayerBarPlacement.swift`: `youtubePlayerBarInset` показывает панель только если
  `currentVideo != nil` и не скрыта (`isHidden`); на страницах без своего видео —
  `youtubePagePlayerBarInset()`; на watch-странице — отдельный inset; Shorts оставляет панель.
- `YouTubeVideoWindowController` + `YouTubeVideoWindowContent` — плавающее окно/PiP:
  - `popOutToWindow()`, `dockInline()`, `toggleFullView(for:)`; при показе окна
    `startPendingFullscreenIfNeeded()` разворачивает на полный экран, когда окно уже разложено
    (`pendingFullscreenOnShow`, `Task.yield` + `layoutSubtreeIfNeeded`), без фиксированной
    задержки 250 мс;
  - авто-скрытие контролов `YouTubeVideoWindowContent` (`UserActivity`, `isRecentlyActive`,
    pointer/меню/volume, `dragStripHeight = 36`, ~3 с простоя, 0.18 с ease-in-out, скрытие
    курсора, пауза удерживает панель);
  - `YouTubeVideoWindowFullscreenPhase`, `YouTubeVideoWindowFullscreenIntentState`,
    `YouTubeVideoWindowFrameAutosaveState`, `YouTubeVideoWindowLevelPolicy`,
    `YouTubeVideoWindowResizeGuard` — состояние/уровень окна/защита ресайза.
- Клавиатура:
  - `YouTubePlaybackKeyCommands.command(keyCode:modifiers:isRepeat:)`:
    Space (49) → `.togglePlayPause`, F (3) → `.toggleFullView`, ↑ (126) → `.volumeUp`,
    ↓ (125) → `.volumeDown`, ← (123) → `.seekBackward` (−5 c), → (124) → `.seekForward` (+5 c).
    Повторы разрешены для стрелок, запрещены для Space/F. **Важно:** NSEvent стрелок приходит
    с флагами `.numericPad` и `.function` — оба вычитаются из значимых модификаторов.
  - `YouTubeKeyActivityMonitor` — локальный монитор `keyDown` для окна; не перехватывает при
    фокусе в `NSText`; при `NSButton` пропускает только стрелки (чтобы не отбирать Space у
    кнопок), а Space/F игнорирует. Обработчики — в `YouTubeInlineVideoControlsModifier`
    (inline) и `YouTubeVideoWindowContent` (плавающее окно); стрелки работают, только если
    `currentVideo != nil`.
  - `YouTubeInlineControlsVisibility.shouldShow` — политика показа контролов на видео:
    показывать при движении/клавише, скрывать после ~3 с простоя на воспроизведении,
    удерживать на паузе/ховере панели/открытом меню/volume/VoiceOver/Tab-навигации.
- Превью перемотки:
  - `YouTubePlayerBar` по `videoId` грузит `youtubePlayer.options.storyboard(for:)`
    (`StoryboardSheet` — сетка кадров из `ytInitialPlayerResponse.storyboards`), первый лист
    префетчит через `ImageCache`.
  - `PlayerBarProgressLane` сообщает `onHoverTimeChange` (время под курсором/при scrub);
    `YouTubePlayerBar` показывает `YouTubeSeekPreviewView` в overlay над панелью (кадр
    storyboard, обрезанный по `StoryboardSheet.Frame.rect`; если storyboard недоступен —
    fallback-обложка `currentVideo.thumbnailURL`; под кадром время `playbackClock`).
  - Позиция вычисляется из ширины панели/блока деталей/кнопок; preview не перехватывает мышь.

### 9.7. Очередь YouTube

- `YouTubePlayerService.queue` — **отдельный** пользовательский список (не путать с
  `upNext`, куда `YouTubeWatchViewModel` кладёт related-видео для «вперёд»).
- `enqueue(_:)` игнорирует Shorts, текущее видео и дубли; `removeFromQueue`, `clearQueue`,
  `playFromQueue(_:)` (снимает `beginIntent`, удаляет элемент, `advance(to:)`).
- `performSkipForward` сначала берёт `queue.first`, потом `upNext.first`.
- `handleVideoEnded` вызывает `playback.end`, и если видео завершилось и очередь не пуста —
  запускает следующее (`playFromQueue`). `setUpNext`/прямой `play` очередь не очищают;
  `stop()` очищает и очередь, и `upNext`.

---

## 10. Воспроизведение YouTube: внутренности (самое важное для отладки)

### 10.1. Компоненты

| Компонент | Ответственность |
|---|---|
| `YouTubePlayerService` | `@Observable` фасад: `currentVideo`, `surfaceLocation` (`none/inline/floating`), `isPlaying`, `progress`, `duration`, `volume`, `playbackRate`, `queue`, `upNext`, `history`, `watchRequest`, `skipNavigationRequest`, `popInRequest`, `watchConclusion`, `playback`, `options` |
| `YouTubeVideoPlayback` | Фаза/намерение (`idle/loading/deferred/live`), `intent` (play/pause, explicit), `relativeSeek`, `pendingSeek`, `progress`, `duration`, `isPlaying`, `isShowingAd`, `isLive`, обработка `applyPlaybackUpdate` |
| `YouTubeVideoOptions` | `qualityLevels`, `preferredQuality`, `userPinnedQuality`, `media` (субтитры/аудиодорожки/качество), `chapters`, `storyboardTask`, `defaultQualityTask`, `qualityRecoveryTask` |
| `YouTubeWatchDocument` | Модель загрузки: token, videoId, `useEmbed` (по умолчанию true), `quality`; строит embed/watch URL, проверяет stage/policy редиректов |
| `YouTubeWatchCoordinator` | Принимает сообщения JS-моста, валидирует токен, обновляет playback/options, обрабатывает `VIDEO_ENDED`/`TOGGLE_FULLSCREEN` и т.п. |
| `YouTubeWatchPlaybackLifecycle` | Сценарий открытия/запуска видео, привязка `next`-данных, восстановление после auth/качества |
| `YouTubeWatchWebView` / поверхность | WKWebView, JS-скрипты, доступ только в своей локации (`inline`/`floating`) |
| `YouTubeVideoWindowController` | Плавающее окно, PiP, полный экран, возврат inline |

### 10.2. Загрузка видео и embed

`YouTubeWatchDocument.url`:

- embed (по умолчанию): `https://www.youtube.com/embed/<videoId>?autoplay=1&origin=https://example.com&vq=<quality>&<tokenKey>=<token>`.
  - `embedQuality(requested)`: `nil` (не выбрано) → `"hd720"`; `"auto"` → `nil`;
    иначе переданный уровень. `vq` добавляется только если quality != nil.
  - Причина: полная watch-страница создаёт WebContent ~600 МБ и service-worker ~166 МБ;
    embed — ~200–230 МБ. Экономия памяти — главная цель форка.
- watch (если `useEmbed == false`): `https://www.youtube.com/watch?v=<id>&token...`,
  `Referer = https://example.com/`.
- `build`/`request`: Referer для embed; токен в URL и query — generation-защита от старых
  сообщений/навигаций. `Stage`: `requested → intermediary → validated → committed → finished`;
  `policy(for:currentURL:)` отменяет/перебиндит запросы вне цепочки навигации.
- При старте видео `YouTubeInlineVideoControlsModifier`/окно дергают `YouTubeWatchSurfaceView`
  только в своей локации; WKWebView не переносится между окнами (иначе чёрный кадр).

### 10.3. Сообщения моста (`STATE_UPDATE` и др.)

- Observer-скрипт шлёт в `youtubePlayer`:
  `STATE_UPDATE` (1 Гц + media events): `isPlaying`, `progress`, `duration`, `videoId`,
  `title`, `isAd`, `isLive`, `mediaIdentity`, `playbackRate` и др.
- `YouTubeWatchCoordinator` проверяет токен (`document.accepts(messageToken:)`) и вызывает
  `YouTubeVideoPlayback.applyPlaybackUpdate`; stale/чужой токен игнорируется.
- `SEEK_RESULT` подтверждает позицию после recovery seek; `VIDEO_ENDED` — один раз на media
  occurrence; `TOGGLE_FULLSCREEN` только по user gesture.
- `YouTubeWatchCommandScripts` умеет читать `qualityLevels`, `captions`, `audioTracks`,
  `storyboardSpec` (`window.ytInitialPlayerResponse.storyboards.playerStoryboardSpecRenderer`),
  выбирать качество/субтитры/аудиодорожку, скрывать chrome страницы и т.п.
- Если что-то «не видно/не играет», сначала смотри `YouTubeVideoPlayback.phase/intent` и
  сообщения `YouTubeWatchCoordinator`; не гадай по SwiftUI.

### 10.4. Качество, субтитры, скорость, звук

- `YouTubeVideoOptions`:
  - `preferredQuality` (private(set)) — последнее выбранное качество; `selectQuality(_:)`
    ставит `preferredQuality = level`, `userPinnedQuality` запоминает ручной выбор;
  - `defaultQualityTask`: после старта (задержки 0/500/1500/3000/6000 мс) проверяет
    `qualityLevels` и применяет потолок по умолчанию (`hd720`), если пользователь не выбрал
    вручную; логирует `Quality cap check: pinned=… current=… levels=… applies=…`;
  - `selectedQuality`/`media` обновляются из `QUALITY_LEVELS`; при смене качества плеер может
    перезагрузить страницу на той же позиции.
- `YouTubePlayerService.qualityGuardTask`:
  - для `hd1080` — 480 с, `hd1440` — 240 с, `hd2160` — 120 с (тик 15 с реального
    воспроизведения); `qualityGuardIntervals`/`qualityGuardTick` инжектируются в init для тестов.
  - по достижении интервала — `playback.reloadForQualityChange(resumeAt:)` (перезагрузка
    embed-страницы на текущей позиции), чтобы освободить WebKit Malloc. На `hd720`/`auto`
    сторожа нет.
  - Фон: WebKit Malloc растёт линейно на высоком разрешении (1080p ~30–40 МБ/мин, 2K/4K
    быстрее, до 1 ГБ); embed уменьшает базовый расход, но не отменяет утечку.
- `selectPlaybackRate(_:)`/`YouTubeWatchScripts.clampedPlaybackRate` (0.25…2);
  `HapticService.toggle()`.
- Громкость: `YouTubePlayerService.volume` (0…1) в `didSet` шлёт `controller.setVolume`;
  `changeVolume(by:)` шагает с клампом (используется стрелками).
- `YouTubeVideoPlayback.seekRelative(by:)` — относительный seek с объединением быстрых
  нажатий в пределах 1 с (`relativeSeek`), `seek(to:)` — абсолютный; во время рекламы
  (`isShowingAd`) seek игнорируется. `seekBackward/seekForward` в сервисе — ±30 с для кнопок;
  стрелки — ±5 с через `changeVolume`/`seekForward(by:5)`.

### 10.5. Окно, поверхность, восстановление

- `surfaceLocation`: `.inline` — видео на watch-странице; `.floating` — плавающее окно/PiP;
  `.none` — нет активного/припарковано. `activeInlineVideoId` — id, который сейчас привязан
  к inline-поверхности. `YouTubeWatchSurfaceView.allowsAttachment(requiredLocation:currentLocation:)`
  монтирует WebView только в совпадающей локации.
- При уходе с watch-страницы (`inlineSurfaceWillDisappear`): если `popOutVideoOnNavigateAway`
  (настройка) — `popOutToWindow()` (видео продолжает играть в плавающем окне), иначе
  `pauseInPlace`/`stop`. При возврате `dockInline`.
- `play(video:usesCookieFreeDataStore:startAt:)`: создаёт/обновляет `currentVideo`, сбрасывает
  `upNext` (но НЕ `queue`), `history`, `relativeSeek`, ставит `surfaceLocation = .inline`,
  `intent = play`, `playback.start` (может использовать cookie-free data store для гостя /
  неперсонального аккаунта).
- `YouTubeVideoWindowController`:
  - `popOutToWindow()` переносит поверхность в окно (`.floating`);
  - `toggleFullView(for:)` из inline переводит окно в fullscreen; из fullscreen — обратно;
    при повторном F в fullscreen окно возвращается inline (`pendingFullscreenOnShow`,
    `isPoppingOutToFullView`, `handleFailedFullscreenEntry`);
  - `performCleanup` сбрасывает флаги/наблюдателей при закрытии окна.
- `stop()` очищает `queue`, `upNext`, `history`, сбрасывает `surfaceLocation = .none`,
  `controller.tearDown()`, но не трогает настройки/UI.

### 10.6. Память и известные цифры

- Idle ~200 МБ (Kaset ~190, Networking ~10–14, GPU ~8).
- Embed 720p: Kaset ~190–205, WebContent ~175–205 (до ~230–300 в зависимости от роликов),
  GPU ~20–75, Networking ~12–14 → суммарно ~500–600 МБ.
- 1080p без ограничения: WebContent растёт ~30–35 МБ/мин (до 570+ МБ за 12 мин), GPU выше.
- 2K/4K — быстрее; quality guard перезагружает страницу на той же позиции, чтобы не копить.
- `ImageCache`: NSCache 120 шт./24 МБ, диск 200 МБ, trim при старте и при записи;
  анимация появления картинок убрана (плавность скролла). При необходимости меняй лимиты
  осознанно (не добавляй `DispatchSourceMemoryPressure` без согласования — ранее откатили).

---

## 11. Настройки, локализация, темы

### 11.1. `SettingsManager`

- `@Observable` singleton на `UserDefaults`, доступ через `@Environment`/`@State private var settings = SettingsManager.shared`.
- Группы: `AppExperience` (`.music/.video`, `includesMusic`), `ContentLanguage`,
  `AppAppearance`, `DeepColorMatch`, `UsesLegacyMacOS15UI`, `ProgressiveBlur`,
  `ShowYouTubeControlsOnVideo` (по умолчанию выкл), `PopOutVideoOnNavigateAway` (по умолчанию вкл),
  `PreferredQuality`/`userPinnedQuality`, `hiddenYouTubePlayerBarControls`,
  `collapsedSidebarSections`, `ShowYouTubeControlsOnVideo`, `YouTubeSidebar`/сайдбар.
- При добавлении настройки: поле + дефолт + миграция при необходимости + UI в `SettingsView` +
  тест, если поведение нетривиально. Не храни в настройках чувствительные данные.

### 11.2. Локализация

- Источник истины: `Sources/Kaset/Resources/Localizable.xcstrings`.
- В рантайме SwiftPM/Xcode читает зеркала `Sources/Kaset/Resources/<lang>.lproj/Localizable.strings`
  (18 языков: ar, de, en, es, fr, id, it, ja, ko, nl, pl, pt, ru, sv, tr, uk, zh-Hans, zh-Hant).
- При добавлении/изменении ключа обновляй **и каталог, и все `.lproj`-файлы** (иначе
  `AppLocalizationTests`/`LocalizationCatalogParityTests` падают: `expected.subtracting(keysByLocale)`).
  Удобный способ — Python-скрипт: загрузить JSON, добавить/обновить `strings[key].localizations[locale].stringUnit`,
  затем дописать строки в `.strings`; формат `.xcstrings` — `json.dumps(..., ensure_ascii=False, indent=2) + "\n"`.
- После правок: `swift test -c debug --filter LocalizationCatalogParityTests` (или
  `AppLocalizationTests`). Новые строки в скомпилированном `.app` требуют копирования обоих
  `lproj` (см. §2.2).
- Siri-фразы: `AppShortcuts.xcstrings` без `.lproj`-зеркал; обновлять при изменении
  `KasetShortcuts`.

### 11.3. Deep Color / визуал

- `DeepColorService` + `Views/DeepColor/*`: извлекает палитру из обложки/кадра (LiveVideoMesh,
  VideoColorSample, `storyboard`), строит `DeepColorTheme`; `.deepColorPage(artwork:)`,
  `.deepColorScope(...)`, `.deepColorText()`, `.topFade(style:)`.
- `.artworkPrimary/.artworkSecondary/.artworkAccent/.artwork(.surface, else:)` — семантические
  цвета, учитывающие тему/Deep Color; используй их, а не `Color.primary`/хардкод, чтобы
  работали светлая/тёмная темы и цветные фоны.
- Liquid Glass: `LiquidGlassCompat` (`compatGlass`, `compatGlassContainer`, `compatGlassID`) —
  на macOS 26 `glassEffect`, на 15.4 — материал-фолбэк. Не использовать `.ultraThinMaterial`
  напрямую. `usesProgressiveBlur`/`TopFade` — размытие под toolbar.

---

## 12. Тестирование и отладка

### 12.1. Принципы

- Новые сервисы/модели/вью-модели/парсеры должны иметь unit-тесты в `Tests/KasetTests/`
  (Swift Testing: `@Suite`, `@Test`, `#expect`, `#require`; не XCTest).
- Тесты с `@MainActor` — `.serialized`; тяжёлые/сетевые — `.timeLimit`.
- Моки:
  - `Helpers/MockYouTubeClient.swift` — `YouTubeClientProtocol`: `homeBundle`, `topicPages`,
    `feeds`, `continuations`, `channelDetail`, `channelTabContent`,
    `channelTabContinuationContent`, `playlistDetail`, `watchNextData`, `watchPages`,
    `subscribedChannels`, `errors: [String: Error]`, `calls`; `record(name, argument, returning:)`
    пишет вызовы в формате `name(arg)`; ошибка ищется по `errors[call] ?? errors[name]`.
  - `Helpers/MockYTMusicClient.swift` — музыкальный клиент.
  - `MockYouTubeWatchPlaybackController.swift` — фейковый WKWebView-контроллер: `volumes`,
    `playbackRates`, `seeks`, `count(_:)` и др.
  - `MockUITestYouTubeClient`/`MockUITestYTMusicClient` — данные для UI-тестов/`UITestConfig`.
- Фикстуры YouTube: `Tests/KasetTests/Fixtures/YouTube/*.json` (channel, home, search,
  watch_next, playlist, guide…). Это **санитизированные** ответы; реальные cookies/токены не
  добавлять. Для новых парсеров можно складывать минимальные inline-JSON прямо в тест
  (`JSON` поддерживает литералы словарей/массивов).
- Проверяй поведение на реальных ответах через `api-explorer`/скачанные публичные страницы,
  но в репозиторий клади только чистые фикстуры/тесты.

### 12.2. Что уже покрыто (ориентиры)

- `YouTubeParserTests`: поиск/фиды, локализованные даты (`localizedLockupStats`), канал и
  плейлист (`channelAndPlaylist`), continuation канала, посты, комментарии, watch-next.
- `YouTubeChannelViewModelTests`: выбор вкладки Videos, пагинация и кэш, подписка и откат.
- `YouTubePlayerServiceTests`: play/pause/seek/volume/rate, очередь (`enqueueVideos`,
  `queuePlaysNext`), качество/`qualityRecovery`, реклама/конец видео, очередь/upNext.
- `YouTubeWatchInteractionTests`: `YouTubePlaybackKeyCommands` (Space/F/стрелки, повторы,
  `function/numericPad`), `allowsAttachment`/surface location.
- `YouTubePlayerBarTests`: ширины кнопок/брейкпоинтов (при добавлении `.queue` обновлены
  278/648).
- `AppLocalizationTests`/`LocalizationCatalogParityTests`: совпадение ключей во всех языках.
- `PlaylistDetailViewModelTests`, `YouTubeHomeViewModelTests`, `YouTubeLoaderTests`,
  `ImageCacheTests`, `DeepColor*`, `MusicStreamTests` и др.
- `YouTubeCleanupTests`: `YouTubeHistoryParser`/`YouTubeHistoryDateParser`, `FEchannels`,
  снапшот и агрегатор, вью-модель «Чистки» (обход, инкремент, отмена, отписка).
- Полный прогон на момент написания: ~1510 тестов, 0 падений (запускай `--no-parallel`).

### 12.3. Отладка в живом приложении

- Сборка/запуск: §2.2; `.build/app/Kaset.app` — актуальная release-копия, но после правок
  её надо пересобрать/подписать/перезапустить; старый процесс не обновляется.
- Доступность/UI-автоматизация: `~/.hermes/tools/cua-driver-0.76.3-darwin-arm64/cua-driver`;
  `get_window_state` (элементы + скриншот), `click` по `element_token` или координатам
  скриншота (`capture_id`), `press_key` (цель — окно), `scroll`, `move_cursor` scope desktop
  (координаты — физические пиксели = screen points × 2; реальный курсор).
- Поиск окон: `list_windows {"pid": ...}`; у плавающего видео/меню слои/окна отличаются —
  ищи окно по размеру/слою. `click` без `capture_id`/фокуса может не сработать, у SwiftUI
  `Menu` пункты доступны в AX-дереве после открытия; меню-поповеры могут быть отдельным окном.
- Логи/трассы: см. §2.2; для WebMedia ищи в `log show` `setVolume`, `seek`,
  `HTMLMediaElement::currentMediaTime`, `YouTubePlayer`.
- При странном поведении SwiftUI (`.task` перезапускается, состояние не обновляется) —
  добавь временную трассу в `NSTemporaryDirectory()`, воспроизведи, прочитай, исправь, убери.

### 12.4. Типичные ошибки/ловушки

- **`VideoCard`/`YouTubeVideoActionsMenu`:** раньше `Menu` на каждой карточке + `.contextMenu`
  тормозили скролл; не возвращай SwiftUI `Menu` внутрь `LazyVGrid` без нужды. Поповер
  действий открывается кнопкой; клики по нему должны идти через `YouTubeVideoActionsContent`.
- **Канал:** `YouTubeChannelParser` должен использовать `pageHeaderViewModel` и
  `selectedTabContent`/`tabContinuation`; не парси вкладки только по английским словам
  «Videos/Shorts» — используй `tabRenderer.endpoint.commandWebMetadata.url`/`params`.
  `getChannel` (browseId без params) может отдать home; видео-вкладка грузится отдельно.
- **Очередь:** `queue` ≠ `upNext`; `setUpNext` вызывается из watch-вью и не должен затирать
  пользовательскую очередь. `play()` не очищает `queue`, `stop()` очищает.
- **Клавиши:** стрелки имеют `.numericPad`/`.function`; `YouTubeKeyActivityMonitor` пропускает
  стрелки при фокусе на кнопке, но не Space/F; иначе кнопки перестанут нажиматься пробелом.
- **Сайдбар:** компактность — это `isSidebarCompact` + env `sidebarIsCompact`, а не
  `NavigationSplitView` `.detailOnly`; native `columnVisibility == .detailOnly` перехватывается
  и превращается в компактный режим. В компактном режиме `CollapsibleSidebarSection` обязан
  показывать строки независимо от `collapsedSidebarSections`.
- **WebView/embed:** не монтируй `YouTubeWatchSurfaceView` в локации, отличной от
  `requiredLocation`; при переносе WKWebView между окнами нужен `moveIntoHierarchy` +
  `needsLayout/needsDisplay`, иначе чёрный кадр. Не возвращай watch-страницу в embed-путь.
- **Память:** не включай 1080p по умолчанию; `hd720` — осознанный дефолт. Не добавляй
  тяжёлые прогревы storyboards/превью без нужды.
- **Сеть/аккаунт:** `YTMusicError.authExpired` на 401/403; смена аккаунта сбрасывает кэши,
  вью-модели и WebView; при старте видео сохраняй watch-маршрут (`preservingVideo`), иначе
  `SessionLifecycle`/`resetForAccountChange` отменит старт.
- **Локализация:** новые `String(localized:)` без записи во все `.lproj` + `.xcstrings`
  ломают тесты и показывают английский ключ; в собранном `.app` обнови обе копии ресурсов.
- **SwiftPM resources:** `Package.swift` исключает `Resources/Localizable.xcstrings` из
  target resources и обрабатывает `.lproj` папки; не переноси каталог в `.process` без
  проверки сборки/тестов.
- **Расширения WebKit:** не удаляй на старте все `WKWebsiteDataTypeServiceWorkerRegistrations` из
  dataStore — это стирает фоновые service worker расширений (SponsorBlock, uBlock Origin Lite),
  и они перестают работать (`WKWebExtensionContextErrorDomain Code=7` в логе
  `com.apple.WebKit:Extensions`). Очистка ограничена записями Google/YouTube
  (`WebKitManager.shouldRemoveServiceWorkerRegistrations`).
- **Иконка приложения:** `AppIcon.icon/icon.json` — красный `fill` (`automatic-gradient`
  `#FF1F57`) и слой `Image Layer Inverted.png` (белый корпус, серые детали, прозрачные
  «зрачки» показывают красный фон). После правки пересобрать `xcrun actool` (как в
  `.github/workflows/tests.yml`) и обновить `Assets.car`, `AppIcon.icns`, `AppIcon.icon`
  в `.build/app/Kaset.app`.
- **Комментарии/правила:** см. §1/§13; `Scripts/comment_lint.py --base` / `--inventory`.

---

## 13. Обязательные правила репозитория (сводка upstream + форк)

- **Секреты:** никогда не коммить реальные cookies, SAPISID, токены, API-ключи, пароли,
  логины/ФИО сотрудников. В коде/тестах/доках/логах — только `"REDACTED"`, `"mock-token"`,
  `"test-cookie"`, фиктивные `ivanov.ivan`. Репозиторий публичный; утечка = компрометация аккаунта.
- **UI-тесты:** не запускать без явной просьбы (занимают экран). Для проверок использовать
  unit-тесты + (при необходимости) ручной запуск приложения.
- **Зависимости:** новые third-party пакеты — только с согласия; сейчас единственный Sparkle.
- **API вместо WebView:** данные — через `YTMusicClient`/`YouTubeClient`; WebView — DRM-плеер
  и вход.
- **API Explorer:** исследования InnerTube — в `Sources/APIExplorer/`, не одноразовыми скриптами.
- **Клавиатура:** стандартные macOS-шорткаты (⌘M/⌘W/⌘Q/⌘H/⌘,) не переопределять; новые
  медиа-шорткаты — по конвенциям macOS/Apple Music + обновлять `docs/keyboard-shortcuts.md`.
- **ADR:** значимые архитектурные решения — в `docs/adr/` (формат решения/контекста/последствий).
- **Комментарии:** не добавлять новые и не переписывать старые; причина — в коде (именах),
  ADR или docs. Исключение — короткие пояснения к неочевидным обходам в форке.
- **Форматирование/линт:** `swiftlint --strict`, `swiftformat`; `.swiftformat --self insert`;
  `print`, `DispatchQueue`, `NavigationView`, `foregroundColor`, `cornerRadius`,
  `contentMargins`, untyped JSON и т.п. запрещены (`swiftlint --strict` подскажет замену).
- **Swift 6:** `@Observable` только с `@MainActor`; новый код — без force unwrap; ошибки — через
  `YTMusicError.authExpired` на 401/403; вместо `.onAppear { Task { ... } }` — `.task`.
- **Локализация:** `.xcstrings` — источник истины, `.lproj` — обязательное зеркало;
  `LocalizationCatalogParityTests` после правок.
- **Git:** в форке сообщения коммитов по-русски (тема ≤ 55, пункты ≤ 120); проверяй
  `git status`/`git diff --check`; не пушь в upstream.

---

## 14. Рецепты типовых изменений

### 14.1. Добавить поле/парсинг в YouTube-ответ

1. Найди поверхность в `YouTubeClient` (или добавь метод в `YouTubeProtocols.swift` + клиент +
   оба мока: `MockYouTubeClient`, `MockUITestYouTubeClient`).
2. Проверь реальный JSON через `swift run api-explorer ...` или сохрани пример в scratch
   (не в репозиторий).
3. Расширь parser (`YouTubeItemParser`/`YouTubeChannelParser`/`YouTubeWatchNextParser` и т.д.),
   модели — с дефолтными значениями.
4. Добавь тест в `Tests/KasetTests/...` на фикстуре/минимальном JSON (проверь обе локали, если
   строки локализуемые).
5. `swift test --filter <новый тест>`, затем полный `--no-parallel`.
6. При необходимости UI — обнови вью и проверь на живом приложении (§2.2).

### 14.2. Добавить вкладку/экран в YouTube

1. `YouTubeRoute`/`YouTubeNavigationItem` + `YouTubeContentView.rootView`/`youtubeNavigationDestinations`.
2. Вью-модель в `ViewModels/YouTube/` с `@MainActor @Observable`, зависимость — протокол
   `YouTubeClientProtocol`; если нужен кэш между переходами — в `YouTubeViewModelStore`.
3. Экран в `Views/YouTube/`, используй общие компоненты (`YouTubeEmptyState`, `ErrorView`,
   `LoadingView`, `CachedAsyncImage`, `VideoCard`, `YouTubeVideoGrid`, `.deepColorPage`,
   `.youtubePagePlayerBarInset()` при необходимости).
4. Тесты вью-модели с `MockYouTubeClient` (загрузка, ошибка, пагинация, отмена/устаревшие
   ответы); UI-тест — только по просьбе.

### 14.3. Изменить плеер/клавиши/качество

- Клавиши: `YouTubePlaybackKeyCommands` + оба обработчика (`YouTubeInlineVideoControlsModifier`,
  `YouTubeVideoWindowContent`) + тесты `YouTubeWatchInteractionTests`.
- Качество: `YouTubeVideoOptions` (`preferredQuality`, `defaultQualityTask`,
  `selectQuality`) + `YouTubeWatchDocument.embedQuality` + тесты
  `YouTubePlayerServiceTests/qualityRecovery`. Помни про `qualityGuardTask` и память.
- Поверхность/окно: `YouTubeWatchSurfaceView`/`YouTubeVideoWindowController`; проверяй
  `allowsAttachment`, `moveIntoHierarchy`, `pendingFullscreenOnShow`; тесты
  `YouTubeWatchSurface*`, `YouTubeVideoWindow*`.
- Полоса прогресса/превью: `PlayerBarProgressLane` (общий с музыкой — не ломай музыку),
  `YouTubePlayerBarTimelineLane`, `YouTubePlayerBar.seekPreviewOverlay`,
  `YouTubeSeekPreviewView`; storyboards приходят из `YouTubeVideoOptions.storyboard(for:)`.

### 14.4. Настройка

`SettingsManager` (поле + дефолт) → `SettingsView` (секция/тумблер/пикер) → использование в
вью/сервисе → тест, если есть логика; при необходимости миграция `UserDefaults`.

### 14.5. Локализация

Добавь ключ в `Localizable.xcstrings` (`localizations[lang].stringUnit`) и во все
`Resources/<lang>.lproj/Localizable.strings`; используй `String(localized:)`/`Text("key")`;
запусти `LocalizationCatalogParityTests`; обнови `.app`-ресурсы для живой проверки (§2.2).

---

## 15. Карта «что искать при проблеме»

| Симптом | Куда смотреть |
|---|---|
| Не грузятся видео/лента | `YouTubeClient`, `APICache`, `YouTubeFeedParser`, `YouTubeClientProtocol` мок/фикстура |
| Нет просмотров/даты | `YouTubeItemParser` (позиционный разбор `metadataRows`), `YouTubeHomeRails` (Continue Watching enrichment) |
| Не открывается канал | `YouTubeChannelParser.detail`, `YouTubeNavigationDestinations`, `YouTubeChannelViewModel` |
| Канал показывает мало видео | continuation (`YouTubeChannelTabContent.continuation`), `loadMoreFooter`, `getChannelTabContinuation` |
| Подписка неверного состояния | `YouTubeChannelViewModel.load` (`getSubscribedChannels`), `setSubscribed`, `detail.isSubscribed` |
| Видео чёрное/не переходит в окно | `YouTubeWatchSurfaceView.allowsAttachment`, `surfaceLocation`, `moveIntoHierarchy`, `YouTubeVideoWindowController` |
| Тормозит плейлист/лента | `VideoCard`/`YouTubeVideoActionsMenu` (не `Menu`), `CachedAsyncImage` (без анимации), `PlaylistDetailView` (без stagger), `YouTubeVideoGrid` |
| Плеер памяти > 600 МБ | embed URL, `vq=hd720`, `qualityGuardTask`, `qualityGuardIntervals`, storyboards/превью, ImageCache |
| Клавиши не работают | `YouTubePlaybackKeyCommands` (флаги), `YouTubeKeyActivityMonitor` (firstResponder/NSButton/NSText), фокус окна, `currentVideo` |
| Превью перемотки не видно | `storyboard(for:)` (nil в embed → fallback thumbnail), `onHoverTimeChange`, overlay/position, `seekPreviewTime` |
| Сайдбар не сворачивается в иконки | `MainWindow.columnVisibility`/`isSidebarCompact`, env `sidebarIsCompact`, `KasetSidebarRow`/`CollapsibleSidebarSection` |
| Строка на английском | нет ключа в `.xcstrings`/`.lproj` или не обновлён `Kaset_Kaset.bundle` |
| Поиск/история/подписки | `YouTubeSearch*`, `YouTubeSearchHistoryClient`, `getFeed(.history/.subscriptions)`, `getSubscribedChannels` |
| Ask Gemini | `YouTubeAskCore`, `YouTubeClient.getWatchPage/loadAskConversation`, `YouTubeAskViewModel` (память только в рамках видео/аккаунта) |
| Музыка/видео конфликтуют | `PlaybackArbiter`, `NowPlayingManager`, `SessionLifecycle` |

---

## 16. Глоссарий

- **Источник / source** — `.music` (YouTube Music) или `.video` (обычный YouTube); переключатель
  внизу сайдбара (`SourceToggleView`).
- **Поверхность / surface** — где смонтирован WKWebView видео: `.inline` (watch-страница),
  `.floating` (плавающее окно/PiP), `.none`.
- **Плавающее окно / PiP** — отдельное окно `YouTubeVideoWindowController`, видео продолжает
  играть при уходе с watch-страницы.
- **Очередь (`queue`)** — пользовательский список YouTube, задаваемый кнопкой «Ещё» →
  «Добавить в очередь»; играет по skipForward/концу видео.
- **`upNext`** — related-видео из watch `next`, fallback для «вперёд», если очередь пуста.
- **Storyboard** — сетка кадров-превью YouTube (`StoryboardSheet`), используется для
  `YouTubeSeekPreviewView` и Deep Color/LiveVideoMesh.
- **Deep Color** — тема, извлечённая из обложки/кадра.
- **Embed** — `youtube.com/embed/<id>` вместо полной watch-страницы (экономия памяти).
- **`vq`** — query-параметр embed с желаемым качеством (`hd720`, `auto` → без параметра).
- **Glass** — Liquid Glass / `compatGlass`-фолбэк.
- **Компактный сайдбар** — узкий рельс с иконками (не путать с полным скрытием колонки).

---

## 17. Полезные ссылки внутри репозитория

- `docs/architecture.md` — сервисы, состояния, парсеры, музыка.
- `docs/youtube.md` — YouTube-режим, плеер-бар, watch-пайплайн, Ask.
- `docs/playback.md` — WebKit-плеер музыки, нативное аудио, очередь, Now Playing.
- `docs/testing.md` — тесты, моки, окружение.
- `docs/keyboard-shortcuts.md` — горячие клавиши.
- `docs/adr/` — принятые архитектурные решения (0026 — генерация/мост WebView, 0032 — Ask,
  0055 — упрощённая архитектура, 0058 — нативное аудио, 0062 — AirPlay и т.д.).
- `AGENTS.md` — этот файл; `CLAUDE.md` — симлинк на него.
