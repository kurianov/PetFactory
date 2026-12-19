# Pet Factory

Roblox-игра «Pet Factory»: карта из 10 личных участков вокруг кольцевой дороги, хаб с фонтаном, общественные здания, три «сюжетные» фабрики на каждом участке.

> **Текущая версия — v6.0 «storybook factories».**  
> Проект сгенерирован совместно с агентом Arena.ai, перенесён и проверен в Roblox Studio (playtest: `validate 1571 проверок OK`, `interior audit 79 322 AABB OK`, 9587 BasePart при цели 9650 и жёстком лимите 9900, сборка ≈ 2.6 сек, ошибок клиента 0).

---

## Быстрый старт в Roblox Studio

Все скрипты версии v6.0 лежат в архиве [`PetFactory_v6.0.zip`](PetFactory_v6.0.zip) (исходники по папкам) и продублированы в читаемом виде в [`current/v6.0/`](current/v6.0).

### Куда вставить 6 скриптов

| Файл | Путь в Studio | Тип |
|------|---------------|-----|
| `MapConfig.lua` | `ReplicatedStorage/Shared/MapConfig` | ModuleScript |
| `MapBuilder.lua` | `ReplicatedStorage/Shared/MapBuilder` | ModuleScript |
| `PlotBuilder.lua` | `ReplicatedStorage/Shared/PlotBuilder` | ModuleScript |
| `ServerMain.server.lua` | `ServerScriptService/ServerMain` | Script |
| `PlotService.lua` | `ServerScriptService/PlotService` | ModuleScript |
| `MapClientFX.client.lua` | `StarterPlayer/StarterPlayerScripts/MapClientFX` | LocalScript |

| Папка | Роль |
|------|------|
| `ReplicatedStorage/Shared` | Folder с ModuleScript: `MapConfig`, `MapBuilder`, `PlotBuilder` |
| `ServerScriptService` | Script `ServerMain` + ModuleScript `PlotService` |
| `StarterPlayer/StarterPlayerScripts` | LocalScript `MapClientFX` |

### Запуск

`ServerMain` при старте:

1. вызывает `MapConfig.validate()` — SAT-проверки планировки, входов, интерьерных зон и уровней;
2. строит карту (`workspace.Map`) с полной очисткой старого (`MapBuilder.clearOld("Map")`);
3. вызывает `PlotBuilder.buildAll(...)`, `PlotBuilder.validateInteriors(...)` и `PlotService.start(workspace.Map)`;
4. печатает отчёт по бюджету деталей.

Ожидаемые строки в Output:

```
[MapConfig] validate v6.0-storybook-factories: геометрия и слои OK (1571 проверок, RingRadius=326.0).
[PlotBuilder] v6 interior audit: OK · 79322 проверок 3D AABB ...
[MapBuilder] BasePart в Map: 9587 / цель 9650 / предел 9900 (в бюджете) ...
[ServerMain] Карта v6.0-storybook-factories собрана за 2.64 сек · участков 10 ...
```

### Важные замечания

- **DataStore в `PlotService` обёрнут в `pcall`**: в локальном Studio без публикации хранилище недоступно — выводится `warn`, карта всё равно собирается, выбор участка не сохраняется.
- **`MapClientFX` читает `SavedQualityLevel` как число** (`1…3`), а не как `Enum`; на слабых устройствах отключает блум и снижает пульс.
- **Нет ни одного `PointLight`** — всё освещение через `Neon`-панели и `Pulse`-анимации.
- `StreamingEnabled`: `TargetRadius = 380`, `MinRadius = 96`; модели участков — `ModelStreamingMode.Atomic`.
- LOD участков: полный до 120 студов, сводка до 300, далее выгрузка; билборды скрываются по дистанции.

---

## Что внутри карты v6.0

- **Хаб** (`r = 96`): мозаичная площадь, многоярусный фонтан со статуей питомца, 4 подиума с яйцами, 10 телепорт-падов, ежедневная награда, табло рейтинга, 6 фонарей без PointLight, арка «PET FACTORY» на северном авеню.
- **Кольцевая дорога** (`R = 238`, ширина 18, 28 сегментов, без нахлёстов) и 4 авеню (0°/90°/180°/270°).
- **Общественные здания**: Музей (колоннада), Обмен (палатка), Pet Park (пергола), Сцена, Кристальный грот (снаружи кольца).
- **10 участков 158×158** на `R = 326`. На каждом участке 3 цеха: **БАНК** (Money), **ЛАБОРАТОРИЯ** (Research), **БАШНЯ ДНК** (Upgrade), двускатная крыша с монетой, купол-обсерватория, колба с ДНК-спиралью.
- **Сюжетные интерьеры v6.0**:
  - Банк: кассовая зона с окошками, очередь, круглое хранилище с вращающимся штурвалом, слитки, чеканный пресс с маховиком, печь, табло курсов, мраморные колонны, кессоны, люстра.
  - Лаборатория: длинный стол с микроскопом и пробирками, реактивные стойки, терминал, доска формул, телескоп у окна, вращающаяся модель ДНК, вытяжной шкаф, потолочные панели.
  - Башня ДНК: высокий реактор, две галереи с перилами, лестница, пульт управления, манометры, трубная гребёнка, котёл, пар.
- **Слоты питомцев**: по 10 капсул на цех (2×5), два десятисегментных `SurfaceGui`-ободка без дополнительных BasePart.
- Палитра, пороги наград, цены открытия слотов, LOD и бюджеты — всё в `MapConfig`.

---

## Структура репозитория

```
PetFactory_v6.0.zip      архив текущей версии (6 скриптов + разметка)
PetFactory_v5.0.zip      архив v5.0
PetFactory_v4.0.zip      архив v4.0
current/v6.0/            читаемые исходники v6.0 (6 файлов .lua)
history/
  v5.0/                  читаемые исходники v5.0
  v4.0/                  читаемые исходники v4.0
  v3.0/                  читаемые исходники v3.0
  v2.1/                  читаемые исходники v2.1
  v2.0/                  читаемые исходники v2.0
screenshots/             скриншоты из Studio (jpg)
```

Небольшие версии 2.0–4.0 продублированы в `history/` в читаемом виде, чтобы их можно было смотреть без распаковки.

### Скриншоты

| Файл | Что на нём |
|------|-----------|
| `screenshots/s_shot1_overview.jpg` | обзор карты (ранняя версия) |
| `screenshots/s_shot2_hub.jpg` | хаб и фонтан |
| `screenshots/s_shot3_plot.jpg` | участок с цехами |
| `screenshots/s_shot4_facade.jpg` | фасад цеха |
| `screenshots/s_shot5_money.jpg` | банк / монетный двор |
| `screenshots/v5_bank_facade.jpg` | банк v5.0, фасад |
| `screenshots/v5_bank_inside.jpg` | банк v5.0, интерьер |
| `screenshots/v5_lab_facade.jpg` | лаборатория v5.0, фасад |
| `screenshots/v5_lab_inside.jpg` | лаборатория v5.0, интерьер |
| `screenshots/v5_upgrade_facade.jpg` | башня ДНК v5.0, фасад |
| `screenshots/v5_upgrade_inside.jpg` | башня ДНК v5.0, интерьер |

---

## История версий

| Версия | Кодовое имя | Что изменилось |
|--------|-------------|----------------|
| **v6.0** | storybook factories | Три сюжетных интерьера, `InteriorZones` + 3D-AABB аудит (79 322 проверки), 10 слотов на цех с двумя сегментными `SurfaceGui`-ободками, SAT-планировщик, бюджеты 9650 / 9900 / 900 на участок, `validate()` пишет `warn` только при нарушениях. |
| **v5.0** | bank-interiors | Банковские интерьеры (касса, хранилище, слитки, пресс, печь), обновлённые фасады и `PlotBuilder`. |
| **v4.0** | layered | Разведённые по высоте настилы (z-fighting исправлен), цельный забор без крестовых углов, животная эмблема, аккуратные входы; закрытые крыши/потолки у всех трёх цехов, фасадная пластика, свои силуэты (двускатная крыша с монетой, купол, колба). |
| **v3.0** | compact | Компактная планировка: `RingRadius = 326`, кольцевая `R = 238`, участок 158×158, хаб 96, все 10 участков на одном списке. |
| **v2.1** | (fixes) | Точечные исправления после v2.0 (5 файлов; `MapBuilder` в поставке v2.1 не обновлялся). |
| **v2.0** | (первая карта) | Первая рабочая версия: 10 участков, кольцевая, хаб, общественные здания, базовая `PlotService`. |

Точные списки файлов каждой версии — в архивах `PetFactory_v4.0.zip`, `PetFactory_v5.0.zip`, `PetFactory_v6.0.zip` и в папках `history/`.

---

## Лицензия и контрибуция

Учебный/личный проект; код сгенерирован в паре с агентом Arena.ai и вручную проверен в Roblox Studio.
