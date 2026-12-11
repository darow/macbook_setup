#!/bin/bash
set -euo pipefail

source "$(cd "$(dirname "$0")" && pwd)/lib/common.sh"

# ══════════════════════════════════════════════════════════════
# Шаг 11: уведомления Календаря — по два оповещения на событие
#
# 1) Дефолт для НОВЫХ событий с точным временем: за 1 минуту.
#    (события «весь день» не трогаем)
# 2) Существующие будущие события (горизонт 2 года) во всех
#    изменяемых календарях приводятся к ровно двум оповещениям:
#    за 1 минуту и за 30 минут до начала. Другие оповещения
#    у этих событий заменяются. Повторы серии — на все будущие.
#    Дни рождения и read-only календари (подписки) пропускаются.
#
# При первом запуске macOS спросит доступ к календарям — нажать
# «Разрешить». Без доступа шаг завершается предупреждением.
# ══════════════════════════════════════════════════════════════

log_info "Дефолтное оповещение для новых событий: за 1 минуту"
# Calendar держит настройки в памяти — закрываем, иначе перезапишет defaults при выходе
killall Calendar 2>/dev/null || true
defaults write com.apple.iCal DefaultTimedAlarmOffset -int -60
log_ok "com.apple.iCal DefaultTimedAlarmOffset = -60"

log_info "Нормализация оповещений существующих событий (за 1 мин и за 30 мин)..."

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

cat > "$TMP_DIR/cal_alarms.swift" <<'EOF'
import Foundation
import EventKit

// Целевые оповещения: за 1 минуту (-60 с) и за 30 минут (-1800 с).
// ВНИМАНИЕ: EKAlarm.relativeOffset — в СЕКУНДАХ.
let targets: [TimeInterval] = [-60, -1800]

let store = EKEventStore()
let sem = DispatchSemaphore(value: 0)
store.requestFullAccessToEvents { granted, _ in
    print("GRANTED=\(granted)")
    sem.signal()
}
if sem.wait(timeout: .now() + 120) == .timedOut {
    print("NO_ACCESS")
    exit(3)
}
guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else {
    print("NO_ACCESS")
    exit(3)
}

let day = Calendar.current
let now = Date()
let horizon = day.date(byAdding: .year, value: 2, to: now)!

let calendars = store.calendars(for: .event).filter { $0.allowsContentModifications }

var totalChanged = 0
for calendar in calendars {
    let pred = store.predicateForEvents(withStart: now, end: horizon, calendars: [calendar])
    let events = store.events(matching: pred)
    var changed = 0
    for event in events {
        // Оставляем только целевые оповещения, лишние убираем.
        let kept = (event.alarms ?? []).filter { alarm in
            targets.contains { abs(alarm.relativeOffset - $0) < 0.5 }
        }
        if kept.count == targets.count { continue } // уже настроено — идемпотентность
        event.alarms = kept
        for t in targets where !kept.contains(where: { abs($0.relativeOffset - t) < 0.5 }) {
            event.addAlarm(EKAlarm(relativeOffset: t))
        }
        // Повторяющаяся серия (не откол) — применяем на все будущие повторы.
        let isSeries = !event.isDetached && (event.recurrenceRules?.count ?? 0) > 0
        let span: EKSpan = isSeries ? .futureEvents : .thisEvent
        do {
            try store.save(event, span: span)
            changed += 1
        } catch {
            print("SAVE_ERR \(calendar.title) «\(event.title ?? "-")»: \(error.localizedDescription)")
        }
    }
    print("\(calendar.title): событий=\(events.count), изменено=\(changed)")
    totalChanged += changed
}
print("TOTAL_CHANGED=\(totalChanged)")
EOF

if ! swift "$TMP_DIR/cal_alarms.swift"; then
    log_warn "Нет доступа к календарям — изменения не применены."
    log_warn "Запусти этот шаг в Terminal и нажми «Разрешить» в диалоге, либо выдай доступ:"
    log_warn "  Системные настройки → Конфиденциальность и безопасность → Календари"
    exit 0
fi

log_ok "Оповещения настроены: за 1 минуту и за 30 минут до начала"
