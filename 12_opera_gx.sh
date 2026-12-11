#!/bin/bash
set -euo pipefail

source "$(cd "$(dirname "$0")" && pwd)/lib/common.sh"

# ══════════════════════════════════════════════════════════════
# Шаг 12: Opera GX — клавиша F12 открывает инструменты разработчика
#
# Opera хранит свои шорткаты в собственном (закрытом) формате и при
# записи Preferences отбрасывает незнакомые ключи, поэтому правка JSON
# ненадёжна. Вместо этого используем уже установленный Karabiner:
# правило «Opera GX: F12 opens Developer Tools» переназначает F12
# на Cmd+Option+I (нативный шорткат DevTools в Opera на macOS) —
# только когда фронтенд-приложением является именно Opera GX
# (bundle id com.operasoftware.OperaGX).
# Повторный запуск безопасен (идемпотентно).
# ══════════════════════════════════════════════════════════════

KARABINER_RULE_SRC="$REPO_ROOT/assets/karabiner/opera_gx_f12_devtools.json"
KARABINER_ASSETS_DIR="$HOME/.config/karabiner/assets/complex_modifications"
KARABINER_RULE_DST="$KARABINER_ASSETS_DIR/opera_gx_f12_devtools.json"
KARABINER_STATE="$HOME/.config/karabiner/karabiner.json"

# Правило из assets кроме того вручную не включается — Karabiner применяет
# только те rules, что перечислены в profiles[].complex_modifications.rules.
# Поэтому правило добавляем и в assets (чтобы его можно было включить
# в Karabiner-Elements), и Регистрируем его активным через karabiner.json.
KARABINER_RULE_TITLE="Opera GX: F12 opens Developer Tools"

if [ ! -d "$HOME/.config/karabiner" ]; then
    log_warn "Karabiner не установлен/не настроен ($HOME/.config/karabiner) — нельзя привязать F12."
    log_warn "Поставь Karabiner-Elements и запусти этот шаг снова."
    exit 1
fi

mkdir -p "$KARABINER_ASSETS_DIR"

log_info "Копирую правило в Karabiner assets..."
cp "$KARABINER_RULE_SRC" "$KARABINER_RULE_DST"
log_ok "$KARABINER_RULE_DST"

# Синхронизируем правило в активном профиле с правилом из assets:
# копия из karabiner.json всегда заменяется свежей версией из assets —
# так правки assets доезжают до karabiner.json, а «заменяем тем же самым»
# не вредит при повторных запусках (правило остаётся одно).
RULE_JSON="$KARABINER_RULE_DST"
set +e
python3 - "$KARABINER_STATE" "$KARABINER_RULE_TITLE" "$RULE_JSON" <<'PYEOF'
import json, os, sys

state, title, rule_path = sys.argv[1], sys.argv[2], sys.argv[3]
with open(state, "r", encoding="utf-8") as f:
    data = json.load(f)

profiles = data.get("profiles", [])
profile = next((p for p in profiles if p.get("selected")), profiles[0] if profiles else None)
if profile is None:
    sys.exit(3)

rules = profile.setdefault("complex_modifications", {}).setdefault("rules", [])

with open(rule_path, "r", encoding="utf-8") as f:
    fresh_rules = json.load(f).get("rules", [])

# Убираем предыдущую копию нашего правила и добавляем свежую из assets.
# Файл пишем всегда: ремап должен точно соответствовать assets
# (source of truth), а повторная запись того же самого безопасна.
profile["complex_modifications"]["rules"] = [
    r for r in profile["complex_modifications"]["rules"]
    if r.get("description", r.get("title", "")) != title
] + [dict(r) for r in fresh_rules]

tmp = state + ".tmp"
with open(tmp, "w", encoding="utf-8") as f:
    json.dump(data, f, ensure_ascii=False, indent=4)
os.replace(tmp, state)
PYEOF
STATUS=$?
set -e

if [ "$STATUS" -eq 0 ]; then
    log_ok "Правило синхронизировано: $KARABINER_RULE_TITLE"
else
    log_err "Не удалось обновить правило в $KARABINER_STATE"
    exit 1
fi

log_info "Karabiner перечитывает karabiner.json автоматически при изменении файла."
log_ok "Готово: в Opera GX клавиша F12 открывает инструменты разработчика (перезапусти Opera)."