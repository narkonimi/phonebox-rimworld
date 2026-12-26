# phonebox-rimworld

Виджет RimWorld для панели [PhoneBox](https://github.com/ersinkoc/phonebox).

Опрашивает [RIMAPI](https://github.com/IlyaChichkov/RIMAPI) (порт 228) и мод PhoneBoxHealth (порт 229), пушит состояние колонистов в PhoneBox (8765).

## Возможности

- Список колонистов — имя, работа, health bar
- Вкладки: Работа / Социум / Персона / Нужды / Здоровье
  - Работа — 23 работы, тап по приоритету циклит 0→1→2→3→4→0
  - Социум — связи + мнения с разбивкой (Поболтали, Противный голос и т.д.)
  - Персона — черты, навыки со страстями
  - Нужды — 8 нужд + настроение + топ-8 мыслей
  - Здоровье — боль, 10 capacities (из мода), травмы с деталями, самолечение
- Ярлыки скорости — rim-speed-0..3
- Ярлык приоритета — rim-work-priority
- Автозапуск — мод стартует rim_watch.py через CreateProcess при загрузке игры; rim_watch сам выходит через 10 сек после закрытия игры

## Требования

- Windows 10/11
- RimWorld 1.7+
- RIMAPI (порт 228)
- PhoneBox (агент на 8765)
- Python 3.8+ (установщик поставит через winget)

## Установка

Через консоль:
    irm https://raw.githubusercontent.com/narkonimi/phonebox-rimworld/main/install-rim.ps1 | iex

Через файл:
    Invoke-WebRequest https://raw.githubusercontent.com/narkonimi/phonebox-rimworld/main/install-rim.ps1 -OutFile install-rim.ps1
    .\install-rim.ps1

## Флаги

- -RimWorldPath <путь> — папка RimWorld (если не указать — найдёт сам)
- -ModsPath <путь> — папка Mods (по умолчанию <RimWorld>\Mods)
- -SkipApiCheck — не требовать ответа RIMAPI
- -Uninstall — удалить мод, виджет, ярлыки

## Удаление

    Invoke-WebRequest https://raw.githubusercontent.com/narkonimi/phonebox-rimworld/main/install-rim.ps1 -OutFile install-rim.ps1
    .\install-rim.ps1 -Uninstall

## Что устанавливается

    <RimWorld>\Mods\PhoneBoxHealth\
      About\About.xml
      Assemblies\PhoneBoxHealth.dll
      scripts\rim_watch.py
      scripts\rim_cmd.py
      scripts\widget_rimworld.html
      scripts\pythonw_path.txt

## Эндпоинты RIMAPI

- GET /version
- GET /game/state
- GET /datetime
- GET /map/weather
- GET /ui/alerts
- GET /colonists/detailed
- GET /work-list (читаем data.work)
- GET /pawns/opinions?pawn_id=N
- POST /colonist/work-priority (тело: id, work, priority 0..4)
- POST /game/speed?speed=N (только query string)

## Проблемы

- Виджет показывает "Не в игре" — RIMAPI не отвечает на 228
- Нет capacities — мод PhoneBoxHealth не загружен, смотри Player.log
- Ярлыки не работают — проверь argument у rim-work-priority в config.json
- Мелькает консоль — все subprocess с CREATE_NO_WINDOW

## Лицензия

MIT
