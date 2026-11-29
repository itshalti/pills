# pills

Плагин-трекер таблеток для [Noctalia](https://noctalia.dev) (v5, plugin API 43+).

<img src="assets/screenshot.png" alt="Pill Tracker panel" width="300">

- Кружок в баре: **красный**, пока сегодня не отмечен приём, **зелёный** после «Выпил». Сброс в 00:00.
- Окно по клику: список таблеток, кнопка «+ Новая таблетка» (название, доза, единица).
- Ползунок «Другая доза через день»: две дозы, чередуются строго через день (40 / 60 мг…), без сбоев на стыке месяцев. Кнопка ⇄ меняет, какая доза сегодня.
- Напоминания (шестерёнка в окне): время начала и интервал повтора — уведомления идут, пока не нажмёшь «Выпил».

## Установка

```bash
noctalia msg plugins source add pills git https://github.com/itshalti/pills
noctalia msg plugins enable halti/pill-tracker
```

Если `enable` пишет, что плагин не найден, значит noctalia ещё не скачала источник: перезапусти noctalia (или перелогинься) и повтори `enable`.

Затем: Настройки → Bar → добавить виджет **Pill Tracker**.

Обновление:

```bash
noctalia msg plugins update pills
```

### Локально (для разработки)

```bash
git clone https://github.com/itshalti/pills ~/noctalia-plugins
noctalia msg plugins source add local path ~/noctalia-plugins
noctalia msg plugins enable halti/pill-tracker
```

Данные (таблетки, отметка, настройки напоминаний) хранятся в
`~/.local/state/noctalia/plugins/data/halti/pill-tracker/data.json`.

## Лицензия

MIT
