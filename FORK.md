# Форк Multica (SourceSurfer/multica)

Этот файл есть только в форке, в upstream (multica-ai/multica) его нет. Его обязан прочитать любой агент или человек, который обновляет форк из upstream или меняет наши доработки.

## Главное правило

После любого обновления из upstream всё, что перечислено в этом файле, остаётся на месте и работает. Если обновление ломает какой-то пункт, чиним пункт или откладываем обновление. Удалять пункт из файла или отключать доработку ради обновления нельзя: это решает только владелец форка.

Каждую новую нашу доработку сразу записываем в раздел «Наши доработки» вместе со способом проверки. То, чего нет в этом файле, при обновлении не защищено.

## Как обновлять

- Обновлять только скриптом `fork/update.ps1 -Mode update` или пунктом «Обслуживание» в claude-config-manager. Скрипт сам проверяет то, что можно проверить автоматически.
- Обновление — это `git merge upstream/main` в `main`. Не rebase и не force push: история `main` в origin не переписывается.
- Никогда не нажимать на GitHub «Sync fork → Discard commits»: эта кнопка удаляет наши коммиты.
- При конфликте скрипт останавливается посреди merge. Конфликт разрешаем так, чтобы сохранилось всё из этого файла, затем `git commit` и `fork/update.ps1 -Mode rebuild`. Если непонятно, как сохранить доработку, — `git merge --abort` и вопрос владельцу.
- После обновления проходим чеклист в конце файла. Пуш в origin (`git push origin main`) — только после того, как чеклист пройден.
- После правок нашего кода: `fork/update.ps1 -Mode rebuild`.
- Пересборка останавливает демон, а вместе с ним задачи, которые агенты выполняют в этот момент.
- Агент Multica запускает `update.ps1` только через `fork/update-detached.ps1` (доработка «Запуск update.ps1 из задачи агента» ниже). Напрямую из задачи агента скрипт умирает на `daemon stop`.

## Наши настройки

### Сборка только из форка

- Сервер и веб собираются из этого репозитория. `docker-compose.selfhost.yml` всегда запускается вместе с `docker-compose.selfhost.build.yml` (образы `multica-backend:dev` и `multica-web:dev`). Официальные образы `ghcr.io/multica-ai/*` не используются, `make selfhost` не запускать.
- CLI собирается из `server/cmd/multica` в `C:/Tools/multica/multica.exe` (папка в PATH пользователя). Официальный CLI, `scripts/install.ps1` и Multica Desktop не ставить.
- Автообновление демона выключено (сборка не из релиза) и должно оставаться выключенным: в `~/.multica/daemon.log` при старте строка `auto-update: disabled`.

### `.env` (не в git, обновления его не трогают)

Скрипт обновления останавливается, если эти значения изменились:

| Ключ | Значение | Зачем |
| --- | --- | --- |
| `APP_ENV` | `development` | нужен для постоянного кода входа |
| `MULTICA_DEV_VERIFICATION_CODE` | `888888` | вход без почты; сервер слушает только 127.0.0.1 |
| `DO_NOT_TRACK` | `true` | выключает ежедневную телеметрию на telemetry.multica.ai |
| `ANALYTICS_DISABLED` | `true` | выключает PostHog |
| `FRONTEND_PORT` | `3010` | порт 3000 на ПК занят Grafana (статистика MCPBay) |

`JWT_SECRET`, `POSTGRES_PASSWORD`, `DATABASE_URL` и `MULTICA_VCS_SECRET_KEY` сгенерированы при установке. Менять их нельзя: пропадёт доступ к базе и к зашифрованным данным. Если в `.env.example` появились новые ключи, скрипт их покажет; переносим в `.env` осознанно, телеметрию и внешние сервисы не включаем.

### Git

- `core.autocrlf=false` и `core.eol=lf` в `.git/config`. Без этого Git для Windows выписывает файлы с CRLF, и сборка web падает на pnpm-патчах.
- `upstream` = `https://github.com/multica-ai/multica.git`, push в upstream отключён.

### Файлы upstream, которые мы изменили

- `AGENTS.md` — раздел `## Fork` в конце файла со ссылкой на этот файл. При конфликте сохранить.

### Запуск

- claude-config-manager → «Фоновые службы» → «Multica»: запуск и остановка Docker-стека и демона. Автозапуска с ПК нет.
- Вход в веб (http://localhost:3010): свой email и код `888888`. Порт 3010, а не 3000: на 3000 работает Grafana; CLI настроен на него же (`multica config set app_url http://localhost:3010`).
- Ярлык «Multica» на рабочем столе — `C:/Tools/multica/launch.ps1`: запускает всё, что не запущено, и открывает `/login`.

## Наши доработки

### Запуск update.ps1 из задачи агента (вне демона)

- Зачем: демон держит задачу агента в Job Object с `KILL_ON_JOB_CLOSE` (`server/pkg/agent/proc_windows.go`). `update.ps1` на шаге CLI делает `daemon stop`, и всё, что агент запустил сам, включая `Start-Process`, умирает вместе с задачей. Поэтому скрипт запускает Планировщик заданий Windows: родитель процесса — служба планировщика, окружение — обычное пользовательское, без `MULTICA_*` задачи.
- Файлы: добавлены `fork/update-detached.ps1` (запуск и статус) и `fork/update-runner.ps1` (выполняется внутри задания планировщика, запускает `update.ps1` и пишет журнал). Файлы upstream не менялись; `update.ps1` изменён один раз — пункт «Замена CLI» ниже. Журналы — `fork/logs/<время>-<режим>.log`, они не в git (`*.log` в `.gitignore`).
- Запуск: `pwsh -NoProfile -ExecutionPolicy Bypass -File fork/update-detached.ps1 -Mode rebuild` (или `-Mode update`). Скрипт регистрирует задание `\Multica\MulticaForkUpdate` от текущего пользователя (без прав администратора, «только когда пользователь вошёл в систему», лимит 2 ч), запускает его и ждёт первой строки журнала. Сам `update.ps1` стартует через `-DelaySeconds` (по умолчанию 30 с), чтобы агент успел закончить ход. Отказ, если запуск уже идёт или работают задачи других агентов (`-Force` — обойти осознанно).
- Окружение Go (добавлено 18.12.2026, T-001): задание Планировщика получает переменные пользователя из реестра (`HKCU\Environment`), а там стоят настройки Go для других проектов — `GOSUMDB=off`, `GOPATH`/`GOCACHE` на `H:\AndroidBuild`, `GOFLAGS=-mod=mod`, свой `GOPROXY`. С `GOSUMDB=off` Go отказывается переключаться на toolchain из `server/go.mod` (`verifying module: checksum database disabled by GOSUMDB=off`), и сборка CLI падает. `update-runner.ps1` перед запуском `update.ps1` очищает эти переменные только для своего процесса (реестр не трогается) и собирает с настройками Go по умолчанию, как демон. В журнале строки `GO-ENV: clearing ...`, `GO-ENV: sum.golang.org | ...` и `GO-VERSION (server/): go version go1.x.y` с версией из `go.mod`. `-Mode dryrun` теперь ещё и собирает CLI во временную папку (строка `DRYRUN: CLI build exit=0`), демон не трогается. Прямой запуск `update.ps1` из нового терминала по-прежнему видит переменные из реестра.
- Замена CLI в `update.ps1` (добавлено 18.12.2026, T-001): `daemon stop` возвращается раньше, чем процесс демона завершится, а пока он жив, `multica.exe` занят. `Move-Item` падал с `Cannot create a file when that file already exists`, демон поднимался со старым CLI, а скрипт всё равно писал `[OK] Done`. Теперь `update.ps1` запоминает PID демона до остановки и ждёт его выхода до 30 с (ничего не завершает), повторяет замену до 10 раз, при неудаче запускает демон со старым CLI и останавливается с `[STOP] The new CLI was not installed`. В конце сверяет версию демона с `fork-<короткий SHA>`, при несовпадении — `[STOP] The daemon does not run fork-...`. В журнале при успехе строки `[OK] Daemon process <PID> exited.` и `[OK] CLI replaced with fork-<SHA>.`
- Агент перед запуском ставит себе пробуждение (`multica issue wakeup create`) и публикует комментарий: его задача прервётся на `daemon stop`, результат он читает в следующем запуске.
- Результат: `fork/update-detached.ps1 -Status` — состояние задания, `LastTaskResult` (код выхода `update.ps1`; 267009 — ещё идёт) и хвост последнего журнала. В конце журнала строки `RESULT: exit=<код>` и `DAEMON-AFTER: running|not running`.
- Как проверить:
  1. Без пересборки: `fork/update-detached.ps1 -Mode dryrun -DelaySeconds 2`, через 10 с `fork/update-detached.ps1 -Status`. Ожидается `LastTaskResult: 0`, в журнале `name=svchost.exe`, `Daemon: running`, `RESULT: exit=0`, `DAEMON-AFTER: running`. Демон не трогается.
  2. Полная: из задачи агента `-Mode rebuild`. Задача агента прерывается, затем в журнале `[OK] Backend /health ok.`, `Daemon: running (...)`, `RESULT: exit=0`, `DAEMON-AFTER: running`; `multica daemon status` показывает версию `fork-<короткий SHA>`.
- Если скрипт упал после остановки демона:
  - Как понять: в журнале `[STOP] ...` (какой шаг), `RESULT: exit=1`, `DAEMON-AFTER: not running`; `-Status` даёт `LastTaskResult: 1`; в веб-интерфейсе среда выполнения офлайн, задачи агентам не стартуют. Агенты в этот момент ничего сделать не могут — действует Николай.
  - Раннер уже сам один раз выполнил `C:\Tools\multica\multica.exe daemon start` (строка `RECOVERY:` в журнале). Если после неё `DAEMON-AFTER: not running`, причина — в хвосте `~/.multica/daemon.log`.
  - `[STOP] CLI build failed; ...` — сборка CLI упала до `daemon stop`, демон работает (`DAEMON-AFTER: running`), CLI не заменён. Причину ищи выше по журналу: строки `go: ...`, `GO-ENV:` и `GO-VERSION`. Проверить без пересборки — `-Mode dryrun`.
  - `[STOP] The new CLI was not installed` или `[STOP] The daemon does not run fork-...` — сервер пересобран, демон работает, но на старом CLI. Смотри строки `[!] Replacing the CLI failed` и `Daemon process ... is still running`; повторить `rebuild`.
  - Если в `C:\Tools\multica` остался `multica.new.exe`, новый CLI не встал на место и установлен старый; повторить `rebuild` после устранения причины.
  - Вернуть демон: `C:\Tools\multica\multica.exe daemon start` в терминале или claude-config-manager → «Фоновые службы» → «Multica». Проверка: `multica daemon status` → `Daemon: running`.
  - `[STOP] Backend /health did not answer ok.` — не поднялся сервер: `wsl -d Ubuntu -u root -e docker ps`, перезапуск стека через claude-config-manager.
  - Процессы `multica` по имени не завершать. Повторный запуск — по новому поручению.

### Заготовка задачи для Диспетчера продуктов (кнопка «+» у проекта Products)

- Зачем: кнопка «+» («New issue in Products») и пункт меню проекта «New issue in this project» открывают уже заполненную задачу для Диспетчера. Остаётся дописать в конец заголовка путь к папке продукта. Исполнитель — руководитель проекта, статус `todo`, черновик другой задачи не затрагивается. Условие: проект называется ровно `Products` и его руководитель — агент; id в коде не зашиты, поэтому работает в любом пространстве. Если проект переименован или руководитель не агент, открывается обычная форма.
- Файлы: добавлен `packages/views/layout/panels/dispatcher-issue-template.ts` — текст шаблона и условие, формулировки менять здесь. Изменены файлы upstream: `packages/views/layout/panels/work-tree.tsx` (импорт шаблона и `openNewIssue` в `ProjectTreeItem`, который вызывают кнопка «+» и пункт меню; при merge сохранить) и `packages/views/layout/panels/work-tree.test.tsx` (тесты «new issue in the dispatcher's Products project»).
- Как проверить:
  1. Тесты: `pnpm --filter @multica/views exec vitest run layout/panels/work-tree.test.tsx` — все проходят.
  2. В вебе нажать «+» у проекта `Products`: заголовок `Подключи продукт: `, курсор в его конце, описание с шестью пунктами, проект Products, исполнитель — его руководитель. То же через меню проекта. У другого проекта форма обычная, пустая. Задачу не создавать.

### Пересборка только веба без остановки демона

- Зачем: `fork/update.ps1` останавливает демон и обрывает задачи агентов. Если изменён только веб (`packages/`, `apps/web`), достаточно заменить контейнер `frontend`: демон, `backend` и `postgres` продолжают работать, веб недоступен несколько секунд. Для правок сервера, CLI или обновления из upstream не подходит, там нужен `update.ps1`.
- Файлы: нет, только команды. Выполнять в WSL из каталога репозитория (`wsl -d Ubuntu -u root --cd /mnt/c/Users/wenze/Work/Internal/Forks/multica -e bash`), всегда с двумя файлами compose:

  ```bash
  docker tag multica-web:dev multica-web:before-<задача>   # старый образ для отката
  F="-f docker-compose.selfhost.yml -f docker-compose.selfhost.build.yml"
  docker compose $F build frontend                          # старый веб в это время работает
  docker compose $F up -d --no-deps --no-build --dry-run frontend   # в списке только frontend
  docker compose $F up -d --no-deps --no-build frontend
  ```

- Откат: `docker tag multica-web:before-<задача> multica-web:dev` и повторить последнюю команду.
- Как проверить: http://localhost:3010 отвечает; `docker ps` — у `multica-backend-1` и `multica-postgres-1` прежние ID и время запуска; `multica daemon status` — прежний PID.

Шаблон записи:

```
### <Название>
- Зачем: <что даёт>
- Файлы: <какие файлы upstream изменены, какие добавлены>
- Как проверить: <конкретное действие и ожидаемый результат>
```

## Чеклист после обновления

1. Merge прошёл без конфликтов, или конфликты разрешены с сохранением всего из этого файла.
2. `fork/update.ps1` дошёл до конца: образы собраны, CLI собран, `/health` отвечает `ok`, демон `running`.
3. Новые ключи из `.env.example` рассмотрены; значения из таблицы `.env` на месте.
4. Вход в веб с кодом `888888` работает.
5. Каждая доработка из раздела «Наши доработки» проверена своим способом.
6. `git push origin main`.
