#!/bin/bash
set -euo pipefail

source "$(cd "$(dirname "$0")" && pwd)/lib/common.sh"

# Персональный CLI-хелпер: один бинарник в PATH с подкомандами, как таргеты в makefile.
# Документация: README.md, раздел «CLI-хелпер f».

BIN_DIR="$HOME/.local/bin"
BIN_PATH="$BIN_DIR/f"

log_info "Установка CLI-хелпера 'f' → $BIN_PATH"

mkdir -p "$BIN_DIR"
cat > "$BIN_PATH" << 'EOF'
#!/bin/bash
# Персональный CLI-хелпер (ставится скриптом macbook_setup/10_cmds.sh).

set -euo pipefail

VAULT_ADDR="https://vault.wildberries.ru"

cmd="${1:-help}"

case "$cmd" in
    help)
        cat << 'HELP'
Usage: f <command>

Commands:
  help     показать этот список
  tlog     логин в Teleport: tsh17 login --proxy=tp.rwb.ru --user=haleckiy.a2
  mcpauth  авторизовать MCP-хаб opencode: opencode mcp auth rwb-mcp-hub (нужно ~раз в 2 недели)
  mcpcheck проверка истечения MCP-токена (ставится в cron): уведомляет и запускает авторизацию при истечении refresh
  git      f git rewrite — перезаписать последний коммит: git add . → commit --amend --no-edit → push --force

  kpods    поды notifier: kubectl -n notifier get pods -o wide
  klogs    работа с логами сервиса notifier; f klogs help — справка
  krestart рестарт деплоя в notifier: f krestart <svc> (rollout restart + status)
  klogin   kube login в stage-кластер: tsh17 kube login k8s.tns-stage-el
  kfw      PG-туннели: f kfw crd|push|router (старт в фоне), f kfw status, f kfw stop — crd:15432 push:15433 router:5432

  vget     секрет из Vault: f vget <path> [field] — без field: список ключей; с field: значение
  vls      список секретов/поддиректорий: f vls <mount[/prefix]> (ключи со слешем — поддиректории)
  vren     продлить токен Vault (renew-self)
  vtok     обновить токен Vault: f vtok [<token>] — без аргумента берёт из буфера обмена, проверяет и сохраняет
  cron     показать все активные crontab'ы: пользователя и системный /etc/crontab
HELP
        ;;
    tlog)
        shift
        exec tsh17 login --proxy=tp.rwb.ru --user=haleckiy.a2 "$@"
        ;;
    mcpauth)
        shift
        # Авторизация OAuth-хаба MCP (rwb-mcp-hub). Интерактивно — открывает браузер.
        # Repo напоминает: повторно авторизоваться нужно ~раз в 2 недели.
        exec opencode mcp auth rwb-mcp-hub "$@"
        ;;
    mcpcheck)
        shift
        # Проверка (ставится в cron): когда refresh-токен MCP-хаба истекает,
        # уведомляет и запускает открытие браузера для авторизации.
        MCPAUTH_JSON="$HOME/.local/share/opencode/mcp-auth.json"
        LOG="$HOME/.mcpauth.log"
        [ -f "$MCPAUTH_JSON" ] || { echo "$(date): mcp-auth.json не найден" >> "$LOG"; exit 0; }
        refresh_exp="$(python3 - <<'PYEOF'
import json,os,base64,time
d=json.load(open(os.path.expanduser("~/.local/share/opencode/mcp-auth.json")))
rt=d["rwb-mcp-hub"]["tokens"]["refreshToken"]
seg=rt.split(".")[1]; seg += "="*(-len(seg)%4)
payload=json.loads(base64.urlsafe_b64decode(seg))
print(int(payload["exp"]))
PYEOF
)"
        now="$(date +%s)"
        # За 1 день до истечения (или после) — уведомляем + открываем браузер.
        if [ "$refresh_exp" -le $(( now + 86400 )) ]; then
            until="$(date -r "$refresh_exp" '+%Y-%m-%d %H:%M')"
            osascript -e "display notification \"MCP-хаб opencode истекает $until. Запускаю авторизацию...\" with title \"f mcpauth\"" 2>/dev/null || true
            echo "$(date): refresh истекает $until — запускаю opencode mcp auth" >> "$LOG"
            # timeout 120: интерактивный OAuth открывает браузер и ждёт; не даём висеть.
            timeout 120 opencode mcp auth rwb-mcp-hub >> "$LOG" 2>&1 || echo "$(date): авторизация прервана/заняла время (код $?)" >> "$LOG"
        fi
        ;;
    git)
        shift
        action="${1:?Использование: f git rewrite}"
        shift || true
        case "$action" in
            rewrite)
                git add .
                git commit --amend --no-edit
                exec git push --force
                ;;
            *)
                echo "Неизвестное действие: $action" >&2
                echo "Использование: f git rewrite" >&2
                exit 1
                ;;
        esac
        ;;
    klogin)
        shift
        exec tsh17 kube login k8s.tns-stage-el "$@"
        ;;
    kpods)
        shift
        exec kubectl -n notifier get pods -o wide "$@"
        ;;
    kfw)
        shift
        action="${1:?Использование: f kfw crd|push|router|status|stop}"
        shift || true
        FWDIR="$HOME/.k8s-fw"
        mkdir -p "$FWDIR"
        case "$action" in
            crd)
                nohup kubectl -n notifier port-forward svc/notifier-crd-pgsql-cl1-stage-haproxy 15432:5000 >"$FWDIR/crd.log" 2>&1 &
                echo $! > "$FWDIR/crd.pid"
                echo "crd: localhost:15432 -> notifier-crd-pgsql (pid $(cat "$FWDIR/crd.pid"))"
                ;;
            push)
                nohup kubectl -n notifier port-forward svc/notifier-push-wrk-pgsql-cl1-stage-haproxy 15433:5000 >"$FWDIR/push.log" 2>&1 &
                echo $! > "$FWDIR/push.pid"
                echo "push: localhost:15433 -> notifier-push-wrk-pgsql (pid $(cat "$FWDIR/push.pid"))"
                ;;
            router)
                nohup kubectl -n sender port-forward svc/sender-router-pgsql-cl1-stage-haproxy 5432:5000 >"$FWDIR/router.log" 2>&1 &
                echo $! > "$FWDIR/router.pid"
                echo "router: localhost:5432 -> sender-router-pgsql (pid $(cat "$FWDIR/router.pid"))"
                ;;
            up)
                for n in crd push; do
                    pf="$FWDIR/$n.pid"
                    if [ -f "$pf" ] && kill -0 "$(cat "$pf")" 2>/dev/null; then
                        echo "$n: уже UP (pid $(cat "$pf"))"
                    else
                        rm -f "$pf"
                        f kfw "$n"
                    fi
                done
                ;;
            status)
                for n in crd push router; do
                    pf="$FWDIR/$n.pid"
                    if [ -f "$pf" ] && kill -0 "$(cat "$pf")" 2>/dev/null; then
                        echo "$n: UP (pid $(cat "$pf"))"
                    else
                        echo "$n: down"
                    fi
                done
                ;;
            stop)
                for n in crd push router; do
                    pf="$FWDIR/$n.pid"
                    if [ -f "$pf" ] && kill "$(cat "$pf")" 2>/dev/null; then
                        echo "$n: stopped"
                    fi
                    rm -f "$pf"
                done
                ;;
            *)
                echo "Неизвестное действие: $action" >&2
                echo "Использование: f kfw crd|push|router|status|stop" >&2
                exit 1
                ;;
        esac
        ;;
    klogs)
        shift
        action="${1:-help}"
        case "$action" in
            help)
                cat << 'KLOGS'
Использование:
  f klogs <svc>          следить за логами: только новые строки с момента подключения (-f, --tail=0)
  f klogs <svc> n        последние n строк (срез, без follow); флаги kubectl пробрасываются (напр. `f klogs svc 50 -f`)
  f klogs clear [svc]    очистить локальный лог svc (crd, push, router, ...)
  f klogs clear all      очистить все локальные логи (~/.k8s-fw/*.log и ~/.vault-renew.log)
  f klogs help           эта справка

Локальные логи — файлы в ~/.k8s-fw/ (вывод фоновых PG-туннелей) и ~/.vault-renew.log (cron Vault).
Логи подов в k8s очистить нельзя — для чистого лога используйте f krestart <svc>.
KLOGS
                ;;
            clear)
                shift
                target="${1:-all}"
                if [ "$target" = "all" ]; then
                    for lf in "$HOME/.k8s-fw"/*.log "$HOME/.vault-renew.log"; do
                        if [ -f "$lf" ]; then
                            : > "$lf"
                            echo "очищен: $lf"
                        fi
                    done
                else
                    lf="$HOME/.k8s-fw/$target.log"
                    if [ -f "$lf" ]; then
                        : > "$lf"
                        echo "очищен: $lf"
                    else
                        echo "❌ лог не найден: $lf" >&2
                        echo "Локальные логи: $(cd "$HOME/.k8s-fw" 2>/dev/null && ls *.log 2>/dev/null | tr '\n' ' ')" >&2
                        exit 1
                    fi
                fi
                ;;
            *)
                svc="$action"
                if [ $# -ge 2 ]; then
                    exec kubectl -n notifier logs --tail="$2" -l "app.kubernetes.io/instance=$svc" --prefix "${@:3}"
                else
                    exec kubectl -n notifier logs --tail=0 -f -l "app.kubernetes.io/instance=$svc" --prefix
                fi
                ;;
        esac
        ;;
    krestart)
        shift
        svc="${1:?Использование: f krestart <svc>}"
        kubectl -n notifier rollout restart "deployment/$svc"
        exec kubectl -n notifier rollout status "deployment/$svc"
        ;;
    vget)
        shift
        path="${1:?Использование: f vget <vault/path> [field]}"
        path="${path#/}"   # ведущий слеш даёт /v1//path — nginx отвечает 307 с HTML-телом
        path="${path%/}"
        field="${2:-}"
        [ -f "$HOME/.vault-token" ] || { echo "Нет $HOME/.vault-token — положи туда Vault-токен" >&2; exit 1; }
        tok="$(cat "$HOME/.vault-token")"
        # Тело и HTTP-код одним запросом: curl -sf при 404/403 падал молча, и даже
        # «поле секрета, переданное как часть пути» выглядело как безликое
        # «запрос не удался».
        raw="$(curl -s --max-time 10 -w '\n%{http_code}' -H "X-Vault-Token: $tok" "$VAULT_ADDR/v1/$path")" || raw=""
        code="${raw##*$'\n'}"
        resp="${raw%$'\n'*}"
        if [ -z "$code" ]; then
            echo "Vault: недоступен (сеть/таймаут) ($path)" >&2
            exit 1
        fi
        if [ "$code" != "200" ]; then
            err="$(printf '%s' "$resp" | jq -r 'if type == "object" and .errors then (.errors | join("; ")) else empty end' 2>/dev/null)"
            if [ -n "$err" ]; then
                echo "Vault: $err ($path)" >&2
            elif [ "$code" = "404" ]; then
                echo "Vault: секрет не найден (404) ($path) — если это поле секрета, передай его вторым аргументом: f vget <path> <field>" >&2
            else
                echo "Vault: HTTP $code ($path)" >&2
                printf '%s\n' "$(printf '%s' "$resp" | head -c 300)" >&2
            fi
            exit 1
        fi
        # curl -s пропускает HTTP 200 с HTML-телом (страница прокси/балансера) —
        # проверяем, что ответ JSON, иначе показываем начало тела вместо ошибки jq.
        if ! printf '%s' "$resp" | jq -e 'type == "object"' >/dev/null 2>&1; then
            echo "Vault: ответ не JSON ($path) — проверь путь (должен быть без /v1/) или смотри тело ниже:" >&2
            printf '%s\n' "$(printf '%s' "$resp" | head -c 300)" >&2
            exit 1
        fi
        # JSON-ошибки Vault ({"errors":[...]}) показываем по-человечески.
        err="$(printf '%s' "$resp" | jq -r 'if .errors then (.errors | join("; ")) else empty end')"
        [ -z "$err" ] || { echo "Vault: $err ($path)" >&2; exit 1; }
        if [ -n "$field" ]; then
            val="$(printf '%s' "$resp" | jq -r --arg f "$field" '.data[$f] // empty')"
            [ -n "$val" ] || { echo "Поле '$field' не найдено в $path" >&2; exit 1; }
            printf '%s\n' "$val"
        else
            printf '%s' "$resp" | jq -r '.data | keys[]'
        fi
        ;;
    vls)
        shift
        path="${1:?Использование: f vls <mount[/prefix]> — список секретов/поддиректорий (KV)}"
        path="${path#/}"   # ведущий слеш даёт /v1//path — nginx отвечает 307 с HTML-телом
        path="${path%/}"
        [ -f "$HOME/.vault-token" ] || { echo "Нет $HOME/.vault-token — положи туда Vault-токен" >&2; exit 1; }
        tok="$(cat "$HOME/.vault-token")"
        resp="$(curl -sf --max-time 10 -H "X-Vault-Token: $tok" "$VAULT_ADDR/v1/$path?list=true")" \
            || { echo "Vault: запрос не удался ($path) — проверь маунт/префикс (регистр важен: services, не Services)" >&2; exit 1; }
        if ! printf '%s' "$resp" | jq -e 'type == "object"' >/dev/null 2>&1; then
            echo "Vault: ответ не JSON ($path) — смотри тело ниже:" >&2
            printf '%s\n' "$(printf '%s' "$resp" | head -c 300)" >&2
            exit 1
        fi
        err="$(printf '%s' "$resp" | jq -r 'if .errors then (.errors | join("; ")) else empty end')"
        [ -z "$err" ] || { echo "Vault: $err ($path)" >&2; exit 1; }
        keys="$(printf '%s' "$resp" | jq -r '.data.keys[]?')"
        [ -n "$keys" ] && printf '%s\n' "$keys" || echo "(пусто)"
        ;;
    vren)
        shift
        [ -f "$HOME/.vault-token" ] || { echo "Нет $HOME/.vault-token — положи туда Vault-токен" >&2; exit 1; }
        tok="$(cat "$HOME/.vault-token")"
        # curl -sf при 4xx/5xx падает молча, а jq на пустом вводе молчит и с 0 —
        # без явной проверки здесь была «тихая» ошибка: exit 22 без единого сообщения.
        resp="$(curl -sf --max-time 10 -X POST -H "X-Vault-Token: $tok" "$VAULT_ADDR/v1/auth/token/renew-self")" \
            || { echo "Vault: продлить токен не удалось (renew-self) — невалиден или истёк? Обнови: f vtok <token>" >&2; exit 1; }
        if ! printf '%s' "$resp" | jq -e 'type == "object"' >/dev/null 2>&1; then
            echo "Vault: ответ не JSON — смотри тело ниже:" >&2
            printf '%s\n' "$(printf '%s' "$resp" | head -c 300)" >&2
            exit 1
        fi
        err="$(printf '%s' "$resp" | jq -r 'if .errors then (.errors | join("; ")) else empty end')"
        [ -z "$err" ] || { echo "Vault: $err" >&2; exit 1; }
        printf '%s' "$resp" | jq -r '"Токен продлён, ttl=" + (.auth.lease_duration|tostring) + "с"'
        ;;
    vtok)
        shift
        newtok="${1:-}"
        [ -z "$newtok" ] && newtok="$(pbpaste 2>/dev/null || true)"
        newtok="$(printf '%s' "$newtok" | tr -d '[:space:]')"
        if [ -z "$newtok" ]; then
            echo "Использование: f vtok [<token>]" >&2
            echo "Без аргумента берёт токен из буфера обмена (pbpaste)." >&2
            exit 1
        fi
        resp="$(curl -sf --max-time 10 -H "X-Vault-Token: $newtok" "$VAULT_ADDR/v1/auth/token/lookup-self")" \
            || { echo "❌ Токен невалиден (lookup-self failed) — НЕ сохранён" >&2; exit 1; }
        printf '%s' "$newtok" > "$HOME/.vault-token"
        chmod 600 "$HOME/.vault-token"
        echo "✔ Токен сохранён в ~/.vault-token, ttl=$(printf '%s' "$resp" | jq -r '.data.ttl')с, policies: $(printf '%s' "$resp" | jq -r '.data.policies | join(",")')"
        ;;
    cron)
        shift
        echo "── crontab пользователя ($(whoami)) ──"
        if crontab -l 2>/dev/null; then
            :
        else
            echo "(пусто)"
        fi
        echo
        echo "── /etc/crontab (системный) ──"
        if [ -f /etc/crontab ] && [ -s /etc/crontab ]; then
            cat /etc/crontab
        else
            echo "(отсутствует или пуст)"
        fi
        ;;
    *)
        echo "Неизвестная команда: $cmd" >&2
        echo "Список команд: f help" >&2
        exit 1
        ;;
esac
EOF
chmod +x "$BIN_PATH"
echo "  ✔ Установлен $BIN_PATH"

# PATH для ~/.local/bin в zsh
if ensure_line_in_file "$HOME/.zshrc" ".local/bin" \
    "# f (персональный CLI-хелпер)" \
    'export PATH="$HOME/.local/bin:$PATH"'; then
    echo "  ✔ ~/.local/bin добавлен в PATH (~/.zshrc)"
else
    echo "  ⏭  PATH уже настроен."
fi

# ── Системный cron: ежечасное продление Vault-токена ─────────
# Аналог crontab-строки: 0 * * * * ~/.local/bin/f vren >> ~/.vault-renew.log 2>&1
if crontab -l 2>/dev/null | grep -qF "f vren"; then
    echo "  ⏭  Cron продления Vault-токена уже настроен."
else
    (crontab -l 2>/dev/null; echo "0 * * * * $BIN_PATH vren >> $HOME/.vault-renew.log 2>&1") | crontab -
    echo "  ✔ Добавлен cron: ежечасно продлевает Vault-токен (лог: ~/.vault-renew.log)"
fi

# ── Системный cron: напоминание/автозапуск авторизации MCP-хаба (раз в сутки) ──
# mcpcheck при истечении refresh-токена (~раз в 2 недели) показывает уведомление
# и запускает opencode mcp auth rwb-mcp-hub (откроет браузер для OAuth).
# Лог: ~/.mcpauth.log
if crontab -l 2>/dev/null | grep -qF "f mcpcheck"; then
    echo "  ⏭  Cron проверки MCP-авторизации уже настроен."
else
    (crontab -l 2>/dev/null; echo "0 9 * * * $BIN_PATH mcpcheck >> $HOME/.mcpauth.log 2>&1") | crontab -
    echo "  ✔ Добавлен cron: ежедневно проверяет MCP-авторизацию (лог: ~/.mcpauth.log)"
fi

log_ok "Готово. Откройте новый терминал (или: source ~/.zshrc) и попробуйте: f help"
