#!/bin/bash
# adapt-to-qwen-offline.sh — детерминированно превращает свежий main
# (обновлённый из upstream) в ветку qwen-macos-offline.
#
# ЗАЧЕМ: наша адаптация на ~95% механическая (переименования + строковая замена
# .claude→.qwen) + набор полностью «наших» файлов. Поэтому обновляться через
# `git merge main` = постоянные конфликты. Вместо этого мы РЕГЕНЕРИРУЕМ ветку:
# берём чистый main и заново прогоняем адаптацию. Конфликтов нет.
#
# ИСПОЛЬЗОВАНИЕ (полный цикл обновления — см. UPDATE.md):
#   git fetch origin
#   git checkout -B qwen-macos-next origin/main    # свежий main из upstream
#   git show origin/qwen-macos-offline:scripts/adapt-to-qwen-offline.sh > /tmp/adapt.sh
#   bash /tmp/adapt.sh --src origin/qwen-macos-offline
#   git add <явные пути> && git commit -m "regen qwen-macos-offline from main vX.Y.Z"
#   # проверить, затем: git branch -f qwen-macos-offline qwen-macos-next && git push (см. UPDATE.md)
#
# Аргументы:
#   --src REF   git-ref предыдущей ветки qwen (источник «наших» файлов).
#               default: origin/qwen-macos-offline (fallback: qwen-macos-offline)
#   --dry-run   показать действия без изменений
#
set -euo pipefail

SRC="origin/qwen-macos-offline"
DRY_RUN=false
while [ $# -gt 0 ]; do
  case "$1" in
    --src)     SRC="$2"; shift 2 ;;
    --dry-run) DRY_RUN=true; shift ;;
    --help|-h) sed -n '2,28p' "$0"; exit 0 ;;
    *) echo "Неизвестный аргумент: $1" >&2; exit 1 ;;
  esac
done

git rev-parse --is-inside-work-tree >/dev/null 2>&1 || { echo "Не git-репозиторий" >&2; exit 1; }
if ! git rev-parse --verify "$SRC" >/dev/null 2>&1; then
  SRC="qwen-macos-offline"
  git rev-parse --verify "$SRC" >/dev/null 2>&1 || { echo "Не найден src-ref ветки qwen" >&2; exit 1; }
fi
echo "=== adapt-to-qwen-offline (src=$SRC, dry-run=$DRY_RUN) ==="

run() { if $DRY_RUN; then echo "  [dry-run] $*"; else eval "$@"; fi; }

# ---------------------------------------------------------------------------
# 1) Переименования (если источник существует)
# ---------------------------------------------------------------------------
echo "[1] Переименования..."
do_mv() { [ -e "$1" ] && { run "git mv -f \"$1\" \"$2\""; echo "  $1 → $2"; } || true; }
do_mv CLAUDE.md QWEN.md
[ -d .claude ] && { run "git mv -f .claude .qwen"; echo "  .claude → .qwen"; } || true
# Остальные CLAUDE.md (seed/, templates/, наборы-заготовки внутри скиллов) — одним
# правилом вместо списка путей. Список ломался на каждом новом скилле, который везёт
# собственный шаблон инструкций: шаг 2 переписывал ВСЕ ссылки на него в QWEN.md, а сам
# файл оставался CLAUDE.md — манифест и скилл указывали на несуществующий файл.
# Так в цикле 10 приехал .qwen/skills/repo-new/assets/repository-skeleton/ (нашло ревью).
# Идёт после переименования каталога, чтобы пути уже были финальными.
while IFS= read -r -d '' f; do
  rel="${f#./}"
  do_mv "$rel" "${rel%CLAUDE.md}QWEN.md"
done < <(find . \( -path './.git' -o -path './.git/*' \) -prune -o \
           -type f -name 'CLAUDE.md' -print0)

# ---------------------------------------------------------------------------
# 2) Строковые замены (URL-safe), кроме CHANGELOG и «наших» файлов
# ---------------------------------------------------------------------------
echo "[2] Строковые замены .claude→.qwen, CLAUDE→QWEN..."
# OWNED восстанавливаются ниже шагом 3 — их перловка не трогает (исключаем).
# macOS-ветка: .gitignore и setup/install-iwe-paths.sh строятся от свежего main
# (правила A18/A17), в OWNED их больше нет — иначе дословный restore откатывал бы
# апстримные правки, которые main уже несёт в macOS-форме.
OWNED="\
.qwen/settings.json|.mcp.json|update.sh|.gitattributes|\
setup-offline.sh|scripts/link-memory.sh|\
MANUAL-JOBS.md|MIGRATION.md|UPDATE.md|scripts/adapt-to-qwen-offline.sh|\
update-manifest.local.json"
if ! $DRY_RUN; then
  while IFS= read -r -d '' f; do
    case "$f" in
      *CHANGELOG.md) continue ;;
      # Переводческий глоссарий — контент о платформе, а не её конфигурация:
      # «Слот exocortex/CLAUDE.md» там термин статьи, а не путь, по которому кто-то ходит.
      ./translation/*) continue ;;
    esac
    rel="${f#./}"
    echo "$rel" | grep -qE "^(${OWNED})$" && continue
    perl -i -pe '
      s/CLAUDE_PROJECT_DIR/QWEN_PROJECT_DIR/g;
      s/\.claude\//.qwen\//g;
      s/\.claude(?![\w.])/.qwen/g;
      s/CLAUDE\.md/QWEN.md/g;
      s/Claude Code/Qwen Code/g;
    ' "$f"
  # Отбор шире, чем «файлы с известным расширением». Прежний набор молча пропускал
  # три класса, и каждый из них ломался функционально (нашло ревью цикла 10):
  #   • без расширения — .githooks/* : фильтры областей внутри хуков остались на
  #     '^\.claude/', поэтому коммит, трогающий только .qwen/, обходил проверки;
  #   • .list / .txt — scripts/hot-files.list (аудитор бюджета искал .claude/rules/*)
  #     и эталон scripts/tests/fixtures/python-resolver-baseline.txt, который
  #     сверяется со сканом уже адаптированного дерева и потому падал целиком;
  #   • .example и точечные файлы (.stignore, .orphan-allowlist) — инструкции и
  #     списки игнорирования, уводившие пользователя в несуществующий .claude/.
  done < <(find . \( -path './.git' -o -path './.git/*' \) -prune -o \
             -type f \( -name '*.sh' -o -name '*.py' -o -name '*.yaml' -o -name '*.yml' \
                     -o -name '*.json' -o -name '*.md' -o -name '*.list' -o -name '*.txt' \
                     -o -name '*.example' -o -name '.stignore' -o -name '.orphan-allowlist' \
                     -o -path './.githooks/*' -o -path './.qwen/bin/*' \) -print0)
  # Авторские пути → плейсхолдеры (на случай утечки в QWEN.md/seed).
  # Paths come from the environment, never a literal: a hardcoded home path would
  # make this sanitizer itself leak it, and the template validator ("no /Users/"
  # check, staged mode since v0.38.0) blocks the commit on it.
  # Override via IWE_AUTHOR_WS / IWE_AUTHOR_HOME when workspace is not $HOME/IWE.
  AUTHOR_WS="${IWE_AUTHOR_WS:-${HOME:-}/IWE}"
  AUTHOR_HOME="${IWE_AUTHOR_HOME:-${HOME:-}}"
  if [ -n "$AUTHOR_HOME" ]; then
    for f in QWEN.md seed/strategy/QWEN.md; do
      [ -f "$f" ] || continue
      # Longest first: workspace path contains the home path as a prefix.
      AWS="$AUTHOR_WS" AHOME="$AUTHOR_HOME" perl -i -pe '
        BEGIN { $ws = quotemeta($ENV{AWS}); $home = quotemeta($ENV{AHOME}); }
        s/$ws/{{WORKSPACE_DIR}}/g;
        s/$home/{{HOME_DIR}}/g;
      ' "$f"
    done
  fi
fi
echo "  ✓"

# ---------------------------------------------------------------------------
# 3) «Наши» файлы — восстановить дословно из ветки qwen ($SRC)
# ---------------------------------------------------------------------------
echo "[3] Восстановление наших файлов из $SRC..."
restore() {
  local p="$1"
  if git cat-file -e "$SRC:$p" 2>/dev/null; then
    run "mkdir -p \"\$(dirname \"$p\")\""
    if $DRY_RUN; then echo "  [dry-run] git show $SRC:$p > $p"; else git show "$SRC:$p" > "$p"; case "$p" in *.sh) chmod +x "$p" ;; esac; fi
    echo "  ✓ $p"
  else
    echo "  ⚠ $SRC:$p не найден — пропуск"
  fi
}
# Единый список «наших» файлов — используется и шагом 3 (восстановление),
# и шагом 7 (детектор дрейфа). Держать в одном месте, чтобы списки не разъезжались.
OWNED_FILES="
.qwen/settings.json
.mcp.json
update.sh
.gitattributes
setup-offline.sh
scripts/link-memory.sh
MANUAL-JOBS.md
MIGRATION.md
UPDATE.md
scripts/adapt-to-qwen-offline.sh
.qwen/owned-baseline.tsv
update-manifest.local.json
.qwen/hooks/qwen-tool-name-shim.sh
scripts/iwe-offline-check.sh
"
for p in $OWNED_FILES; do
  restore "$p"
done

# ---------------------------------------------------------------------------
# 4) Guard «нет планировщика» — вставить после shebang, если маркера ещё нет
# ---------------------------------------------------------------------------
echo "[4] Guard'ы offline/no-scheduler..."
GUARD_MARK="OFFLINE / NO-SCHEDULER GUARD (qwen-macos-offline)"
GUARD_FILE="$(mktemp)"
cat > "$GUARD_FILE" <<'GB'
# === OFFLINE / NO-SCHEDULER GUARD (qwen-macos-offline) ===
# Эта ветка: macOS, сознательно без планировщика (launchd) — политика офлайн-сборки.
# Установка задач по расписанию не выполняется. Рабочие скрипты роли запускаются
# ВРУЧНУЮ — см. MANUAL-JOBS.md в корне репозитория.
echo "[$(basename "$(dirname "$0")")] Планировщик отключён (offline-сборка). Запуск задач — вручную, см. MANUAL-JOBS.md" >&2
exit 0
# === /GUARD ===
GB
# Портируемо: awk читает блок из файла (getline), без многострочных -v.
insert_after_shebang() {
  local f="$1" mark="$2"
  [ -f "$f" ] || { echo "  ○ $f нет — пропуск"; return; }
  grep -qF "$mark" "$f" && { echo "  ○ $f уже с guard"; return; }
  if $DRY_RUN; then echo "  [dry-run] guard → $f"; return; fi
  awk -v bf="$GUARD_FILE" 'NR==1{print; while((getline l < bf)>0) print l; close(bf); next} {print}' "$f" > "$f.tmp" \
    && mv "$f.tmp" "$f" && chmod +x "$f"
  echo "  ✓ guard → $f"
}
for f in roles/extractor/install.sh roles/strategist/install.sh roles/synchronizer/install.sh \
         setup/optional/setup-cloud-scheduler.sh setup/optional/setup-calendar.sh \
         scripts/setup-extractor-feeders.sh scripts/server-calendar.sh scripts/server-news.sh; do
  insert_after_shebang "$f" "$GUARD_MARK"
done

# agent-trace-uploader: особый offline-guard (после set -uo pipefail)
ATU=".qwen/hooks/agent-trace-uploader.sh"
if [ -f "$ATU" ] && ! grep -qF "OFFLINE GUARD (qwen-macos-offline branch)" "$ATU"; then
  if ! $DRY_RUN; then
    perl -0777 -i -pe 's/(set -uo pipefail\n)/$1\n# === OFFLINE GUARD (qwen-macos-offline branch) ===\n# Эта ветка работает без интернета. Загрузка трейсов в облако невозможна.\n# Локальные NDJSON сохраняются на диске. Удали блок, чтобы включить загрузку.\necho "agent-trace-uploader: offline-режим — загрузка пропущена" >&2\nexit 0\n# === \/OFFLINE GUARD ===\n\n/' "$ATU"
  fi
  echo "  ✓ offline-guard → $ATU"
else
  echo "  ○ $ATU уже с guard или отсутствует"
fi

# A10 — setup-local-gateway: своя формулировка, типовой guard соврал бы про планировщик.
# Three independent blockers, none of them fixable by the user:
#   1. install needs the network (git clone + npm ci), and this branch is offline;
#   2. the daemon expects a long-running service layout the offline build does not set up;
#   3. the gateway arbitrates locks between SEVERAL agents; an offline install
#      runs a single one.
# Guard, not deletion: docs/AGENT-VENDOR-SETUP.md links the script and
# update-manifest.json lists it — removing the file would desync both.
SLG="setup/optional/setup-local-gateway.sh"
if [ -f "$SLG" ] && ! grep -qF "LOCAL-GATEWAY GUARD (qwen-macos-offline branch)" "$SLG"; then
  if ! $DRY_RUN; then
    perl -0777 -i -pe 's/(set -euo pipefail\n)/$1\n# === LOCAL-GATEWAY GUARD (qwen-macos-offline branch) ===\n# Шлюз недоступен в этой сборке по трём независимым причинам: установка требует\n# сети (git clone + npm ci); демон рассчитан на постоянный сервис, которого\n# офлайн-установка не разворачивает; координация нужна лишь при нескольких\n# агентах, а offline-установка одиночная. Удали блок, если условия изменились.\necho "Локальный шлюз координации агентов недоступен в сборке qwen-macos-offline:" >&2\necho "  установка требует интернета, а демон рассчитан на постоянный сервис." >&2\necho "  Шлюз нужен только при нескольких агентах на одной машине — одиночной установке он не требуется." >&2\nexit 0\n# === \/LOCAL-GATEWAY GUARD ===\n\n/' "$SLG"
  fi
  echo "  ✓ A10 local-gateway guard → $SLG"
else
  echo "  ○ $SLG уже с guard или отсутствует"
fi

# A11 — user-owned files in the runtime builder: a CHECK, deliberately not an edit.
# The protection itself lives in setup/build-runtime.sh on main (ported wholesale from
# upstream, issues #327/#348) and arrives here with every regeneration. Re-inserting it
# from the adapter would make the branch a second source of truth for the same logic and
# let the two drift apart. If a future main ever loses the guard, params.yaml is
# overwritten on every install and the user's settings vanish without a word — hence a
# loud complaint here rather than a silently broken build.
BRT="setup/build-runtime.sh"
if [ ! -f "$BRT" ]; then
  echo "  ⚠ A11: $BRT отсутствует — проверить нечего" >&2
elif grep -q "is_protected_user_file" "$BRT"; then
  echo "  ✓ A11: защита пользовательских файлов на месте"
else
  echo "  ⚠ A11: в $BRT НЕТ функции is_protected_user_file." >&2
  echo "    Настройки пользователя (params.yaml, memory/MEMORY.md) будут затёрты" >&2
  echo "    при каждой установке. Почини main форка — перенеси файл из upstream/main," >&2
  echo "    затем пересобери ветку. Публиковать сборку в таком виде нельзя." >&2
fi

# ---------------------------------------------------------------------------
# 5) Вставные блоки README / QWEN.md (переносим из $SRC между маркерами)
# ---------------------------------------------------------------------------
echo "[5] Блоки README/QWEN..."
insert_block_after() {
  local file="$1" anchor="$2" begin="$3" end="$4" srcfile="$5"
  [ -f "$file" ] || { echo "  ○ $file нет — пропуск"; return; }
  grep -qF "$begin" "$file" && { echo "  ○ $file уже с блоком"; return; }
  local bf; bf="$(mktemp)"
  git show "$SRC:$srcfile" 2>/dev/null | awk -v b="$begin" -v e="$end" '$0~b{f=1} f{print} $0~e{f=0}' > "$bf"
  [ -s "$bf" ] || { echo "  ⚠ блок $begin не найден в $SRC:$srcfile"; rm -f "$bf"; return; }
  if $DRY_RUN; then echo "  [dry-run] блок → $file"; rm -f "$bf"; return; fi
  awk -v anc="$anchor" -v bf="$bf" '
    {print}
    !done && index($0,anc){print ""; while((getline l < bf)>0) print l; close(bf); done=1}
  ' "$file" > "$file.tmp" && mv "$file.tmp" "$file"
  rm -f "$bf"
  echo "  ✓ блок → $file"
}
# README: вставить после первой строки "---"
insert_block_after README.md "---" "QWEN-OFFLINE:BEGIN" "QWEN-OFFLINE:END" README.md
# QWEN.md: вставить после H1
insert_block_after QWEN.md "# Инструкции для всех репозиториев" "QWEN-OFFLINE-ENV:BEGIN" "QWEN-OFFLINE-ENV:END" QWEN.md

# ---------------------------------------------------------------------------
# 6) macOS/offline нормализация (WP-25 Ф3) — идемпотентно
# ---------------------------------------------------------------------------
echo "[6] macOS/offline нормализация..."
if ! $DRY_RUN; then
  # A4: export IWE_WORKSPACE в bootstrap (day-open использует $IWE_WORKSPACE для репо-путей).
  BOOT=".qwen/lib/iwe-env-bootstrap.sh"
  if [ -f "$BOOT" ] && ! grep -q 'export IWE_WORKSPACE=' "$BOOT"; then
    perl -i -pe 's{^(export IWE_ROOT="\$\{IWE_ROOT:-\$WORKSPACE_DIR\}")$}{$1\nexport IWE_WORKSPACE="\$\{IWE_WORKSPACE:-\$WORKSPACE_DIR\}"}' "$BOOT"
    echo "  ✓ A4 IWE_WORKSPACE → $BOOT"
  else
    echo "  ○ A4 IWE_WORKSPACE уже есть / нет файла"
  fi

  # A3: ссылки на скрипты $IWE_WORKSPACE/scripts, {{WORKSPACE_DIR}}/scripts → $IWE_SCRIPTS
  #     (в offline-модели скрипты лежат в FMT-подпапке = $IWE_SCRIPTS, не в корне workspace).
  while IFS= read -r -d '' f; do
    perl -i -pe 's{\$IWE_WORKSPACE/scripts/}{\$IWE_SCRIPTS/}g; s{\{\{WORKSPACE_DIR\}\}/scripts/}{\$IWE_SCRIPTS/}g;' "$f"
  done < <(find .qwen/skills -name 'SKILL.md' -print0)
  echo "  ✓ A3 пути скриптов → \$IWE_SCRIPTS (SKILL.md)"

  # A5: day-open шаг 1b (gh issues / fmt-critical-alert) требует сети+gh → offline-пометка.
  DO=".qwen/skills/day-open/SKILL.md"
  if [ -f "$DO" ] && ! grep -qF 'OFFLINE: gh/сеть недоступны' "$DO"; then
    perl -i -pe 's{^(### 1b\. GitHub Issues)$}{$1\n> **OFFLINE: gh/сеть недоступны — шаг 1b пропустить** (нет gh CLI и интернета).}' "$DO"
    echo "  ✓ A5 gh offline-пометка → day-open"
  else
    echo "  ○ A5 пометка уже есть / нет файла"
  fi

  # A6: day-open не звать update.sh --check daily (offline: обновления вручную по UPDATE.md;
  #     еженедельная проверка целостности сотен файлов без сети всё равно не находит обновлений).
  if [ -f "$DO" ]; then
    perl -i -pe 's{`cd "\$IWE_TEMPLATE" && bash update\.sh --check 2>&1`}{(offline) обновления приходят вручную (распаковка ZIP, см. `UPDATE.md`); ежедневная `update.sh --check` пропускается}g' "$DO"
    echo "  ✓ A6 update.sh --check убран из daily day-open"
  fi

  # A7: обёртка top-level {"additionalContext":…} → {"hookSpecificOutput":{hookEventName,additionalContext}}.
  #     Qwen Code для UserPromptSubmit/PostToolUse инъектит контекст через hookSpecificOutput.additionalContext;
  #     top-level поле additionalContext вне hookSpecificOutput может игнорироваться (в Claude Code работает — не наш случай).
  #     Событие берётся из строки заголовка "# Event: <Name>". Идемпотентно (skip если уже hookSpecificOutput).
  wrap_ac() {
    local f="$1"
    [ -f "$f" ] || { echo "  ○ A7 нет файла $f"; return; }
    grep -q 'hookSpecificOutput' "$f" && { echo "  ○ A7 $f уже обёрнут"; return; }
    local ev
    ev=$(grep -m1 '^# Event:' "$f" | sed -E 's/^# Event:[[:space:]]*([A-Za-z]+).*/\1/')
    [ -n "$ev" ] || ev="UserPromptSubmit"
    perl -i -pe 'BEGIN{$e=shift} s/^\{"additionalContext": (.*)\}[ \t]*$/{"hookSpecificOutput": {"hookEventName": "$e", "additionalContext": $1}}/' "$ev" "$f"
    echo "  ✓ A7 additionalContext → hookSpecificOutput ($ev) в $f"
  }
  for h in wp-gate-reminder close-gate-reminder protocol-completion-reminder; do
    wrap_ac ".qwen/hooks/$h.sh"
  done

  # A8: резолв WORKSPACE_DIR через $QWEN_PROJECT_DIR.
  #     Хуки берут корень workspace как "${WORKSPACE_DIR:-$HOME/IWE}". Workspace может
  #     лежать вне $HOME/IWE (например ~/Work/IWE), а WORKSPACE_DIR хукам никто не
  #     экспортирует (iwe-env-bootstrap.sh хуки не подключают) → путь не совпадает и хук
  #     молча выходит (все они exit 0 by design). QWEN_PROJECT_DIR выставляет сам Qwen Code
  #     = корень workspace (в settings.json по нему резолвятся все пути хуков). Идемпотентно.
  ws_fallback() {
    local f="$1"
    [ -f "$f" ] || { echo "  ○ A8 нет файла $f"; return; }
    grep -q 'WORKSPACE_DIR:-\$HOME/IWE' "$f" || { echo "  ○ A8 $f уже резолвит / нет паттерна"; return; }
    perl -i -pe 's{\$\{WORKSPACE_DIR:-\$HOME/IWE\}}{\$\{WORKSPACE_DIR:-\$\{QWEN_PROJECT_DIR:-\$HOME/IWE\}\}}g' "$f"
    echo "  ✓ A8 WORKSPACE_DIR → \$QWEN_PROJECT_DIR fallback в $f"
  }
  #     Область — только .qwen/hooks: QWEN_PROJECT_DIR гарантированно выставлен лишь для
  #     хук-субпроцессов, которые порождает Qwen Code. Скрипты в scripts/ пользователь
  #     запускает из терминала, где этой переменной нет → там правило было бы холостым
  #     (их лечение — подключение iwe-env-bootstrap.sh, отдельный разбор).
  while IFS= read -r h; do
    ws_fallback "$h"
  done < <(grep -rl 'WORKSPACE_DIR:-\$HOME/IWE' .qwen/hooks 2>/dev/null)

  # A12: ручные роли (MANUAL-JOBS.md) запускают qwen, а не claude (WP-47 Ф4, 05.10).
  #     strategist.sh и extractor.sh ищут программу `claude` и без неё падают, а у Qwen
  #     другие ключи: он отвергает неизвестные (yargs .strict()), поэтому
  #     --dangerously-skip-permissions (extractor) и имя модели Claude (strategist передаёт
  #     --model claude-sonnet-4-6 для session-prep) до него доходить не должны. --allowedTools
  #     с именами Claude Qwen принимает: делит по запятым и сопоставляет Read/Bash/Edit…
  #     со своими (packages/core/src/permissions/rule-parser.ts, сверено 05.10, 9766e72).
  #     Шаблон оставил точку подмены AI_CLI/AI_CLI_EXTRA_FLAGS (AR.293) — правило только
  #     заполняет её, если вызывающий ничего не задал и qwen установлен. Вставка перед
  #     строкой AI_CLI="${AI_CLI:-$CLAUDE_PATH}"; нет строки → громкое предупреждение.
  a12_insert() { # <file> <extra assignment line or empty>
    local f="$1" extra="$2"
    [ -f "$f" ] || { echo "  ⚠ A12 нет файла $f"; return; }
    grep -q 'QWEN-OFFLINE:A12' "$f" && { echo "  ○ A12 $f уже переключён"; return; }
    grep -q '^AI_CLI="\${AI_CLI:-\$CLAUDE_PATH}"$' "$f" || { echo "  ⚠ A12 $f: не нашёл строку AI_CLI=… — шаблон поменял точку подмены, разобрать вручную"; return; }
    A12_EXTRA="$extra" perl -i -pe '
      if (/^AI_CLI="\$\{AI_CLI:-\$CLAUDE_PATH\}"$/) {
        my $x = $ENV{A12_EXTRA} ne "" ? "    $ENV{A12_EXTRA}\n" : "";
        $_ = "# QWEN-OFFLINE:A12 — this fork drives role scripts with Qwen Code, not Claude Code.\n"
           . "# Only when the caller set nothing: an explicit AI_CLI / AI_CLI_EXTRA_FLAGS still wins.\n"
           . "# Qwen rejects unknown flags, so no --dangerously-skip-permissions and no Claude model\n"
           . "# name (the flags below replace the --model argument); Claude tool names are accepted.\n"
           . "if [ -z \"\${AI_CLI:-}\" ] && command -v qwen >/dev/null 2>&1; then\n"
           . "    AI_CLI=\"\$(command -v qwen)\"\n"
           . "    AI_CLI_EXTRA_FLAGS=\"\${AI_CLI_EXTRA_FLAGS:---allowedTools Read,Write,Edit,Glob,Grep,Bash}\"\n"
           . $x
           . "fi\n# /QWEN-OFFLINE:A12\n" . $_;
      }' "$f"
    echo "  ✓ A12 роль → qwen в $f"
  }
  a12_insert roles/strategist/scripts/strategist.sh ""
  # extractor: inbox-проход берёт свои ключи из IWE_EXTRACTOR_INBOX_AI_FLAGS (без Bash).
  a12_insert roles/extractor/scripts/extractor.sh \
    'IWE_EXTRACTOR_INBOX_AI_FLAGS="${IWE_EXTRACTOR_INBOX_AI_FLAGS:---allowedTools Read,Write,Edit,Glob,Grep}"'

  # A13: форковые файлы, которые нужны УСТАНОВЛЕННОЙ среде, — в update-manifest.json
  #     (WP-47 Ф4, 05.10). update.sh доставляет только пути из манифеста, а манифест
  #     приходит из main. Прослойка .qwen/hooks/qwen-tool-name-shim.sh (цикл 11) в нём не
  #     значилась: setup-offline.sh копирует .qwen/ целиком, поэтому новая установка её
  #     получала, а обновлённая — нет. При этом .qwen/settings.json (в манифесте) уже
  #     ссылался на неё → 11 хуков, вкл. защиту секретов, на такой машине не запускались.
  #     Найдено предкоммитной проверкой manifest-coverage. sha256 — по факту файла ветки.
  A13_FILES=".qwen/hooks/qwen-tool-name-shim.sh scripts/iwe-offline-check.sh"
  python3 - update-manifest.json $A13_FILES <<'A13PY'
import hashlib, json, sys
manifest_path, paths = sys.argv[1], sys.argv[2:]
with open(manifest_path, encoding="utf-8") as fh:
    data = json.load(fh)
listed = {entry.get("path") for entry in data.get("files", [])}
added = []
for path in paths:
    if path in listed:
        print(f"  ○ A13 {path} уже в манифесте")
        continue
    with open(path, "rb") as fh:
        digest = hashlib.sha256(fh.read()).hexdigest()
    data["files"].append({"path": path, "sha256": digest})
    added.append(path)
if added:
    with open(manifest_path, "w", encoding="utf-8") as fh:
        json.dump(data, fh, indent=2, ensure_ascii=False)
        fh.write("\n")
    for path in added:
        print(f"  ✓ A13 {path} → update-manifest.json")
A13PY

  # A14: restore-from-exocortex.sh — каталог памяти Qwen и ссылка на него через
  #     scripts/link-memory.sh (WP-47 цикл 13; macOS-ветка — та же делегация). Шаблон
  #     считает слаг по-клодовски (tr '/_.' '-'), а Qwen — по sanitizeCwd (плюс привязка
  #     к ближайшему git root) → restore промахивался мимо памяти. link-memory.sh —
  #     единственный владелец формулы; на macOS он делает нативный симлинк.
  #     Якоря ищутся в тексте ПОСЛЕ шага 2 (.claude→.qwen уже заменено). Нет ровно одного
  #     якоря слага и двух вызовов ln -s → громкое предупреждение, файл не трогается.
  RFE="scripts/restore-from-exocortex.sh"
  A14_ANCHOR=$(cat <<'A14A'
WORKSPACE_SLUG=$(printf '%s' "$WORKSPACE_DIR" | tr '/_.' '-')
COMPUTED_MEMORY="$HOME/.qwen/projects/${WORKSPACE_SLUG}/memory"
A14A
)
  A14_HEAD=$(cat <<'A14H'
# QWEN-OFFLINE:A14 — каталог памяти Qwen и ссылку на него ведёт scripts/link-memory.sh:
# там единственная формула (POSIX-санитизация без нижнего регистра, ближайший git root,
# QWEN_HOME) и нативный симлинк. Комментарий выше про слаг описывает формулу Claude.
LINK_MEMORY_SH="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/link-memory.sh"
if [ ! -f "$LINK_MEMORY_SH" ]; then
    echo "Не найден $LINK_MEMORY_SH: без него каталог памяти Qwen не вычислить. Обнови папку FMT целиком." >&2
    exit 1
fi
COMPUTED_MEMORY=$(bash "$LINK_MEMORY_SH" --workspace "$WORKSPACE_DIR" --print-target) || exit 1
# Ссылка workspace/memory → каталог памяти (шаг 3). link-memory.sh делает нативный
# симлинк и никогда не подменяет его копией.
# Чужой каталог (IWE_MEMORY_SRC) link-memory.sh не знает — для него прежний ln -s.
link_memory_dir() {
    if [ "$MEMORY_DST" = "$COMPUTED_MEMORY" ]; then
        run_cmd bash "$LINK_MEMORY_SH" --workspace "$WORKSPACE_DIR"
    else
        run_cmd ln -s -- "$MEMORY_DST" "$LINK"
    fi
}
# /QWEN-OFFLINE:A14
A14H
)
  A14_LN='run_cmd ln -s -- "$MEMORY_DST" "$LINK"'
  if [ ! -f "$RFE" ]; then
    echo "  ⚠ A14 нет файла $RFE"
  elif grep -q 'QWEN-OFFLINE:A14' "$RFE"; then
    echo "  ○ A14 $RFE уже переключён"
  else
    a14_counts=$(A="$A14_ANCHOR" L="$A14_LN" perl -0777 -ne '$a = () = /\Q$ENV{A}\E\n/g; $l = () = /\Q$ENV{L}\E/g; print "$a $l"' "$RFE")
    if [ "$a14_counts" != "1 2" ]; then
      echo "  ⚠ A14 $RFE: якоря не сошлись (слаг/ln -s = $a14_counts, ждали 1 2) — шаблон переписал файл, разобрать вручную"
    else
      # Порядок важен: сначала вызовы ln -s → link_memory_dir, потом вставка — иначе замена
      # задела бы запасной ln -s внутри самой функции (рекурсия; поймано пересборкой цикла 13).
      A="$A14_ANCHOR" H="$A14_HEAD" L="$A14_LN" perl -0777 -i -pe 's/\Q$ENV{L}\E/link_memory_dir/g; s/\Q$ENV{A}\E\n/$ENV{H}\n/' "$RFE"
      echo "  ✓ A14 каталог памяти и ссылка через link-memory.sh в $RFE"
    fi
  fi

  # A15: .qwen/hooks/.orphan-allowlist — хуки, которые ветка осознанно не подключает
  #     (WP-47 цикл 13). Файл шаблонный: без правила scripts/check-orphan-hooks.sh падает
  #     на собранной ветке. pack-creator-spf-guard.sh ветка подключает (через прослойку),
  #     поэтому его строка шаблона снимается.
  OAL=".qwen/hooks/.orphan-allowlist"
  if [ ! -f "$OAL" ]; then
    echo "  ⚠ A15 нет файла $OAL"
  elif grep -q 'QWEN-OFFLINE:A15' "$OAL"; then
    echo "  ○ A15 $OAL уже дополнен"
  else
    perl -i -ne 'print unless /^pack-creator-spf-guard\.sh\b/' "$OAL"
    cat >> "$OAL" <<'A15'
# QWEN-OFFLINE:A15 — не подключены в ветке qwen-macos-offline (правило A15 адаптера).
session-open-gate.sh        # A19 научил session-guard писать QWEN_CODE_SESSION_ID через HARNESS_SESSION_ID, но сам хук и его подключение через шим под Qwen живьём не проверены: он блокировал бы каждый git commit/push. Следующий шаг: отдельный живой прогон на целевом Mac, затем подключение.
pull-on-touch.sh            # офлайн-сборка: git pull без сети не нужен, обновления приходят архивом (UPDATE.md). Следующий шаг: нет, пока сборка офлайн.
memory-write-permission.sh  # PermissionRequest не подключён: семантика в Qwen 0.27.2 живьём не проверена. Следующий шаг: живой прогон, затем подключение.
A15
    echo "  ✓ A15 $OAL: session-open-gate, pull-on-touch внесены; pack-creator-spf-guard снят"
  fi

  # A16: .qwen/hooks/session-end-status.sh — заглушка «нет интернета» (WP-47 цикл 14, 26.10).
  #     Хук конца сессии зовёт agent-status-report.sh, а тот пишет статус агента в базу Neon
  #     через psql (нужны ~/IWE/.secrets/neon-urls.env и psql). Это единственный АВТОМАТИЧЕСКИЙ
  #     сетевой выход ветки, и прокси его не остановил бы (psql идёт мимо). Заглушка — как у
  #     agent-trace-uploader.sh (шаг 4): безусловный выход. Хук обязан печатать «{}» в stdout.
  #     Вставка сразу после `set -uo pipefail`; якорь ровно один, иначе громкий отказ.
  SES=".qwen/hooks/session-end-status.sh"
  if [ ! -f "$SES" ]; then
    echo "  ⚠ A16 нет файла $SES"
  elif grep -q 'OFFLINE GUARD (qwen-macos-offline branch, A16)' "$SES"; then
    echo "  ○ A16 $SES уже с заглушкой"
  else
    a16_n=$(grep -c '^set -uo pipefail$' "$SES" || true)
    if [ "$a16_n" != "1" ]; then
      echo "  ⚠ A16 $SES: якорь «set -uo pipefail» найден $a16_n раз (ждали 1) — шаблон переписал хук, разобрать вручную"
    else
      perl -0777 -i -pe 's/(\nset -uo pipefail\n)/$1\n# === OFFLINE GUARD (qwen-macos-offline branch, A16) ===\n# Эта ветка работает без интернета. Хук писал бы статус агента в базу Neon через psql\n# (нужны файл секретов и psql), а прокси такой канал не останавливает. Удали блок,\n# чтобы включить запись статуса. Контракт хука: в stdout печатается {}.\necho '"'"'{}'"'"'\nexit 0\n# === \/OFFLINE GUARD ===\n/' "$SES"
      echo "  ✓ A16 заглушка → $SES"
    fi
  fi

  # A17: setup/install-iwe-paths.sh берётся из свежего main (macOS-архитектура уже там:
  #      workspace/.iwe-paths, .zshenv + .bashrc, условный IWE_SESSIONS_ROOT, owner-guard
  #      через --skip-zshenv). Адаптер только проверяет ожидаемые свойства и НЕ
  #      переписывает файл. Расхождение — громкий FAIL: молча вернуться к копии нельзя,
  #      иначе rc-файлы пользователя потеряют zsh-строку (главный путь macOS-ветки).
  IWP="setup/install-iwe-paths.sh"
  if [ ! -f "$IWP" ]; then
    echo "  ⚠ A17: $IWP отсутствует — шаблон перенёс файл, разобрать вручную" >&2
  elif ! grep -q 'zshenv' "$IWP"; then
    echo "  ⚠ A17: в $IWP нет упоминания .zshenv — main переписал логику rc-файлов, разобрать вручную" >&2
  elif ! grep -q -- '--skip-zshenv' "$IWP"; then
    echo "  ⚠ A17: в $IWP пропал owner-guard (--skip-zshenv)" >&2
  else
    echo "  ✓ A17 install-iwe-paths.sh из main (zshenv + owner-guard на месте)"
  fi

  # A18: .gitignore строится от свежего main и дополняется здесь. Шаг 2 в него не заходит:
  #      файл без расширения не попадает в отбор, поэтому .claude.md.base и .claude/state/
  #      игнорировали бы несуществующие пути, а .qwen.md.base и .qwen/state/ остались бы
  #      неигнорированными. Замены делаем тут, затем добавляем эталоны правил и памяти.
  #      Идемпотентно: повторный прогон ничего не меняет.
  if [ -f .gitignore ]; then
    before_gitignore="$(cksum < .gitignore)"
    perl -i -pe 's/\.claude\.md\.base/.qwen.md.base/g; s/\.claude\//.qwen\//g' .gitignore
    [ "$before_gitignore" = "$(cksum < .gitignore)" ] || echo "  ✓ A18 Qwen-пути → .gitignore"
  fi
  if [ -f .gitignore ] && ! grep -qxF '.qwen-memory.baseline/' .gitignore; then
    {
      echo ""
      echo "# Эталоны офлайн-ветки (update.sh): правила и память «что положили в прошлый раз»."
      grep -qxF '.qwen-rules.baseline/' .gitignore || echo '.qwen-rules.baseline/'
      echo '.qwen-memory.baseline/'
    } >> .gitignore
    echo "  ✓ A18 offline-эталоны → .gitignore"
  else
    echo "  ○ A18 .gitignore уже с offline-эталонами"
  fi

  # A9: та же задача, что A7 (top-level additionalContext → hookSpecificOutput), но для
  #     lazy-context-loader: он собирает ответ внутри python-heredoc через json.dumps,
  #     а не отдаёт готовой JSON-строкой, поэтому построчное правило A7 его не ловит.
  #     Идемпотентно (skip если уже hookSpecificOutput).
  LCL=".qwen/hooks/lazy-context-loader.sh"
  if [ -f "$LCL" ] && ! grep -q 'hookSpecificOutput' "$LCL"; then
    perl -i -pe "s/json\.dumps\(\{'additionalContext': (.*)\}\)/json.dumps({'hookSpecificOutput': {'hookEventName': 'UserPromptSubmit', 'additionalContext': \$1}})/" "$LCL"
    echo "  ✓ A9 additionalContext → hookSpecificOutput (UserPromptSubmit) в $LCL"
  else
    echo "  ○ A9 $LCL уже обёрнут / нет файла"
  fi

  # A19: main v0.43.0 ввёл разделение семейств агентов (_caller_resolution, _caller_agent,
  #      _agent_family_of, _caller_harness_id) только для claude (CLAUDE_CODE_SESSION_ID) и
  #      codex (CODEX_THREAD_ID). Добавляем qwen (QWEN_CODE_SESSION_ID) как равноправное
  #      семейство: ambiguous при >=2 одновременных идентификаторах, _caller_agent возвращает
  #      qwen-code при одном QWEN_CODE_SESSION_ID, _caller_harness_id для qwen* возвращает
  #      QWEN_CODE_SESSION_ID. Якорь проверяется точно и громко останавливает регенерацию.
  SG="scripts/session-guard.sh"
  if [ ! -f "$SG" ]; then
    echo "  ⚠ A19 нет файла $SG — шаблон перенёс session-guard, разобрать вручную"
  elif grep -q 'QWEN-OFFLINE:A19' "$SG"; then
    echo "  ○ A19 $SG уже с Qwen-идентификатором"
  else
    python3 - "$SG" <<'A19PY'
import sys
from pathlib import Path

path = Path(sys.argv[1])
text = path.read_text(encoding="utf-8")
old = '''_caller_resolution() {
  if [ -n "${CLAUDE_CODE_SESSION_ID:-}" ] && [ -n "${CODEX_THREAD_ID:-}" ]; then echo ambiguous
  elif [ -n "${IWE_AGENT:-}" ]; then echo explicit
  elif [ -n "${CLAUDE_CODE_SESSION_ID:-}" ] || [ -n "${CODEX_THREAD_ID:-}" ]; then echo inferred
  else echo none
  fi
}

_caller_agent() {  # default agent name for this caller
  if [ -n "${IWE_AGENT:-}" ]; then echo "$IWE_AGENT"
  elif [ -n "${CODEX_THREAD_ID:-}" ] && [ -z "${CLAUDE_CODE_SESSION_ID:-}" ]; then echo codex
  else echo claude-code
  fi
}

_agent_family_of() {  # <agent> -> claude | codex | other
  case "$1" in
    claude*) echo claude ;;
    codex*) echo codex ;;
    *) echo other ;;
  esac
}

# Own conversation id of the caller acting as <agent>; prints nothing when the
# caller has none: ambiguous environment, an agent family without a native id
# (Kimi, Hermes, Grok), or IWE_AGENT naming another family than <agent>.
_caller_harness_id() {  # <agent>
  local family native=""
  [ "$(_caller_resolution)" != ambiguous ] || return 0
  family=$(_agent_family_of "$1")
  if [ -n "${IWE_AGENT:-}" ] && [ "$(_agent_family_of "$IWE_AGENT")" != "$family" ]; then
    return 0
  fi
  case "$family" in
    claude) native="${CLAUDE_CODE_SESSION_ID:-}" ;;
    codex) native="${CODEX_THREAD_ID:-}" ;;
  esac
  [[ "$native" =~ ^[a-zA-Z0-9][a-zA-Z0-9._-]{0,255}$ ]] || return 0
  printf '%s\\n' "$native"
}'''
new = '''# QWEN-OFFLINE:A19 — семейство qwen (QWEN_CODE_SESSION_ID) наравне с claude и codex.
_caller_id_count() {
  local n=0
  [ -n "${CLAUDE_CODE_SESSION_ID:-}" ] && n=$((n + 1))
  [ -n "${CODEX_THREAD_ID:-}" ] && n=$((n + 1))
  [ -n "${QWEN_CODE_SESSION_ID:-}" ] && n=$((n + 1))
  echo "$n"
}

_caller_resolution() {
  local id_count
  id_count=$(_caller_id_count)
  if [ "$id_count" -ge 2 ]; then echo ambiguous
  elif [ -n "${IWE_AGENT:-}" ]; then echo explicit
  elif [ "$id_count" -eq 1 ]; then echo inferred
  else echo none
  fi
}

_caller_agent() {  # default agent name for this caller
  if [ -n "${IWE_AGENT:-}" ]; then echo "$IWE_AGENT"
  elif [ -n "${QWEN_CODE_SESSION_ID:-}" ] && [ -z "${CLAUDE_CODE_SESSION_ID:-}" ] && [ -z "${CODEX_THREAD_ID:-}" ]; then echo qwen-code
  elif [ -n "${CODEX_THREAD_ID:-}" ] && [ -z "${CLAUDE_CODE_SESSION_ID:-}" ] && [ -z "${QWEN_CODE_SESSION_ID:-}" ]; then echo codex
  else echo claude-code
  fi
}

_agent_family_of() {  # <agent> -> claude | codex | qwen | other
  case "$1" in
    claude*) echo claude ;;
    codex*) echo codex ;;
    qwen*) echo qwen ;;
    *) echo other ;;
  esac
}

# Own conversation id of the caller acting as <agent>; prints nothing when the
# caller has none: ambiguous environment, an agent family without a native id
# (Kimi, Hermes, Grok), or IWE_AGENT naming another family than <agent>.
_caller_harness_id() {  # <agent>
  local family native=""
  [ "$(_caller_resolution)" != ambiguous ] || return 0
  family=$(_agent_family_of "$1")
  if [ -n "${IWE_AGENT:-}" ] && [ "$(_agent_family_of "$IWE_AGENT")" != "$family" ]; then
    return 0
  fi
  case "$family" in
    claude) native="${CLAUDE_CODE_SESSION_ID:-}" ;;
    codex) native="${CODEX_THREAD_ID:-}" ;;
    qwen) native="${QWEN_CODE_SESSION_ID:-}" ;;
  esac
  [[ "$native" =~ ^[a-zA-Z0-9][a-zA-Z0-9._-]{0,255}$ ]] || return 0
  printf '%s\\n' "$native"
}'''
if text.count(old) != 1:
    raise SystemExit(
        f"A19: блок _caller_resolution.._caller_harness_id найден {text.count(old)} раз (ждали 1) — main переписал session-guard"
    )
path.write_text(text.replace(old, new, 1), encoding="utf-8")
A19PY
    echo "  ✓ A19 session-guard.sh: семейство qwen и QWEN_CODE_SESSION_ID"
  fi

  # A20: шим хуков препендит системные пути к PATH, поэтому первый python3 может быть
  #      3.9 или без PyYAML, а пригодный лежит дальше (на офлайн-mac — ~/.local/bin).
  #      После четырёх стандартных кандидатов перебираем ВСЕ записи PATH, не ослабляя
  #      ворота версии и PyYAML. Две копии резолвера обязаны остаться побайтно равными.
  for PYC in scripts/lib/find-python3.sh .qwen/lib/find-python3.sh; do
    if [ ! -f "$PYC" ]; then
      echo "  ⚠ A20 нет файла $PYC — шаблон перенёс резолвер Python, разобрать вручную"
      continue
    fi
    if grep -q 'QWEN-OFFLINE:A20' "$PYC"; then
      echo "  ○ A20 $PYC уже перебирает PATH"
      continue
    fi
    python3 - "$PYC" <<'A20PY'
import sys
from pathlib import Path

path = Path(sys.argv[1])
text = path.read_text(encoding="utf-8")
old = '''for cand in "${candidates[@]}"; do
    resolved=$(command -v "$cand" 2>/dev/null) || continue
    if ! python_meets_version "$resolved"; then
        continue
    fi
    if $stdlib_only || "$resolved" -c "import yaml" >/dev/null 2>&1; then
        printf '%s\\n' "$resolved"
        exit 0
    fi
done
'''
new = '''python_is_usable() {  # <interpreter>
    python_meets_version "$1" || return 1
    $stdlib_only || "$1" -c "import yaml" >/dev/null 2>&1
}

for cand in "${candidates[@]}"; do
    resolved=$(command -v "$cand" 2>/dev/null) || continue
    if python_is_usable "$resolved"; then
        printf '%s\\n' "$resolved"
        exit 0
    fi
done

# QWEN-OFFLINE:A20 — a hooks shim prepends system paths, so PATH's first
# python3 can be 3.9 while a suitable interpreter lives later (~/.local/bin).
# Walk every PATH entry after the fixed candidates, keeping both gates. The
# loop reads through process substitution, so `exit` leaves this script, not a
# subshell; directories with spaces stay intact because the split is on ':'.
while IFS= read -r _py_dir; do
    [ -n "$_py_dir" ] || _py_dir="."
    resolved=$(command -v "$_py_dir/python3" 2>/dev/null) || continue
    if python_is_usable "$resolved"; then
        printf '%s\\n' "$resolved"
        exit 0
    fi
done < <(printf '%s\\n' "$PATH" | tr ':' '\\n')
'''
if text.count(old) != 1:
    raise SystemExit(f"A20: якорь цикла кандидатов найден {text.count(old)} раз (ждали 1) — main переписал резолвер")
path.write_text(text.replace(old, new, 1), encoding="utf-8")
A20PY
    echo "  ✓ A20 $PYC: перебор PATH после стандартных кандидатов"
  done
  if [ -f scripts/lib/find-python3.sh ] && [ -f .qwen/lib/find-python3.sh ]; then
    cmp -s scripts/lib/find-python3.sh .qwen/lib/find-python3.sh \
      || { echo "  ⚠ A20 копии резолвера разошлись — регенерацию остановить" >&2; exit 1; }
    echo "  ✓ A20 обе копии резолвера совпадают"
  fi

  # A21: агент wp-sync-actualizer в шаблоне несёт шапку Claude Code. Под Qwen
  #      model: sonnet даёт 404 «model does not exist», а Read/Bash/Edit — мёртвые
  #      имена. Меняем ТОЛЬКО шапку: тело записка с целевого Mac не подтверждала.
  WSA=".qwen/agents/wp-sync-actualizer.md"
  if [ ! -f "$WSA" ]; then
    echo "  ⚠ A21 нет файла $WSA — шаблон перенёс агента, разобрать вручную"
  elif grep -q 'QWEN-OFFLINE:A21' "$WSA"; then
    echo "  ○ A21 $WSA уже с Qwen-шапкой"
  else
    python3 - "$WSA" <<'A21PY'
import sys
from pathlib import Path

path = Path(sys.argv[1])
text = path.read_text(encoding="utf-8")
old = "model: sonnet\ntools: Read, Bash, Edit\n"
new = (
    "# QWEN-OFFLINE:A21 — Qwen Code: наследовать модель вызывающего, имена инструментов Qwen.\n"
    "model: inherit\ntools: read_file, run_shell_command, edit\n"
)
if text.count(old) != 1:
    raise SystemExit(f"A21: шапка агента не найдена ровно один раз ({text.count(old)}) — main переписал frontmatter")
path.write_text(text.replace(old, new, 1), encoding="utf-8")
A21PY
    echo "  ✓ A21 $WSA: model inherit и Qwen-инструменты"
  fi

  # A22: main 0.42.1/0.42.2 ввёл fail-closed этаж destructive-guard. После замены
  #      .claude→.qwen содержимое трёх эталонных сценариев меняется, поэтому их исходные
  #      sha256 в DG_LEGACY_SHA256 блокировали бы каждую shell-команду. Пересчитываем
  #      константы по фактическим файлам ветки и затем обновляем ВСЕ sha256 манифеста:
  #      A13 добавляет форковые пути, а A14/A16 и другие правила меняют уже учтённые файлы.
  DG=".qwen/hooks/destructive-guard.sh"
  if [ -f "$DG" ]; then
    python3 - "$DG" <<'A22PY'
import hashlib
import re
import sys
from pathlib import Path

guard = Path(sys.argv[1])
text = guard.read_text(encoding="utf-8")
match = re.search(r"DG_LEGACY_NAMES=\(([^)]*)\)", text)
if match is None:
    raise SystemExit("A22: DG_LEGACY_NAMES не найден")
names = match.group(1).split()
if not names:
    raise SystemExit("A22: пустой DG_LEGACY_NAMES")
digests = []
for name in names:
    legacy = guard.parent / "destructive-guard.d" / f"{name}.sh"
    if not legacy.is_file():
        raise SystemExit(f"A22: нет {legacy}")
    digests.append(hashlib.sha256(legacy.read_bytes()).hexdigest())
replacement = "DG_LEGACY_SHA256=(\n" + "".join(f"  {digest}\n" for digest in digests) + ")"
text, count = re.subn(
    r"DG_LEGACY_SHA256=\(\n(?:  [0-9a-f]{64}\n)+\)", replacement, text, count=1
)
if count != 1:
    raise SystemExit("A22: DG_LEGACY_SHA256 не найден или имеет неожиданную форму")
guard.write_text(text, encoding="utf-8")
A22PY
    echo "  ✓ A22 sha256 этажа destructive-guard пересчитаны"
  fi
  python3 - update-manifest.json <<'A22PY'
import hashlib
import json
from pathlib import Path

manifest = Path("update-manifest.json")
data = json.loads(manifest.read_text(encoding="utf-8"))
for entry in data.get("files", []):
    path = Path(entry["path"])
    if not path.is_file():
        raise SystemExit(f"A22: путь манифеста отсутствует: {path}")
    entry["sha256"] = hashlib.sha256(path.read_bytes()).hexdigest()
manifest.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
A22PY
  echo "  ✓ A22 sha256 update-manifest.json обновлены по дереву ветки"
fi
echo "  ✓"


# ---------------------------------------------------------------------------
# 7) Детектор дрейфа «наших» файлов (WP-25, 27.07)
# ---------------------------------------------------------------------------
# ЗАЧЕМ: шаг 3 восстанавливает «наши» файлы ДОСЛОВНО — апстрим-правки в них теряются
# целиком. Для чисто форковых файлов (setup-offline.sh, UPDATE.md, этот скрипт и др.)
# это правильно: в шаблоне их нет. Но часть файлов смешанной природы — форковая политика
# плюс содержимое, которое живёт и развивается в шаблоне (.qwen/settings.json — список
# подключённых хуков; update.sh; .gitignore). Для них дословное восстановление молча
# откатывает апстрим.
#
# UPDATE.md («Если upstream сломал наш файл») предписывает сверяться с main вручную после
# каждой регенерации, но ручной шаг ничем не запускается — за 3 цикла его не выполнили ни
# разу, и расхождение копилось незаметно: так был потерян хук memory-exocortex-sync
# (подключён в шаблоне с v0.35.4, до ветки не доехал) — см. A8.
#
# Этот шаг не чинит и не мержит — он делает потерю ВИДИМОЙ: показывает апстрим-коммиты,
# которые мы в свою версию файла ещё не сверяли. Решение о переносе принимает мейнтейнер.
# Только чтение, на результат регенерации не влияет.
#
# ЯКОРЬ — реестр .qwen/owned-baseline.tsv (строки «<наш файл>\t<SHA main>»): до какого
# коммита шаблона файл сверён. По датам это НЕ определяется: регенерация переписывает все
# файлы разом, поэтому «дата последнего изменения в ветке» = дата последней регенерации,
# а не дата, когда содержимое действительно писали (первая версия этого детектора на такой
# эвристике давала ложное «дрейфа нет»).
#
# ПОРЯДОК РАБОТЫ: перенёс апстрим-правку в свою версию (или осознанно отказался) →
# обнови SHA в реестре на текущий main. Пока SHA старый, файл будет в отчёте.
echo
echo "[7] Дрейф «наших» файлов (апстрим-правки, которые не сверены)..."
MAIN_REF="${MAIN_REF:-origin/main}"
git rev-parse --verify -q "$MAIN_REF" >/dev/null 2>&1 || MAIN_REF="HEAD"
BASELINE_FILE=".qwen/owned-baseline.tsv"

drift_files=0
drift_commits=0
for bp in $OWNED_FILES; do
  # Соответствие в шаблоне: тот же путь, но .qwen → .claude (расходится только settings.json).
  # Особые пары (в шаблоне файл называется иначе) — явным списком: смешанная природа
  # setup-offline.sh (перенос upstream-правок setup.sh) без этого оставалась невидимой
  # (UPDATE.md требовал смотреть diff руками каждый цикл).
  case "$bp" in
    setup-offline.sh) mp="setup.sh" ;;
    *) mp="${bp/#.qwen\//.claude/}" ;;
  esac
  # Нет в шаблоне → файл чисто форковый, дословное восстановление правомерно.
  git cat-file -e "$MAIN_REF:$mp" 2>/dev/null || continue

  base=""
  [ -f "$BASELINE_FILE" ] && base=$(awk -F'\t' -v f="$bp" '$1==f{print $2; exit}' "$BASELINE_FILE")
  if [ -z "$base" ] || ! git rev-parse --verify -q "$base" >/dev/null 2>&1; then
    echo "  ? $bp — нет отметки сверки в $BASELINE_FILE (добавь строку «$bp<TAB><SHA main>»)"
    drift_files=$((drift_files + 1))
    continue
  fi

  n=$(git log --oneline "$base..$MAIN_REF" -- "$mp" 2>/dev/null | wc -l | tr -d ' ')
  [ "${n:-0}" -gt 0 ] 2>/dev/null || continue
  drift_files=$((drift_files + 1))
  drift_commits=$((drift_commits + n))
  echo "  ⚠ $bp — $n апстрим-коммит(ов) в $mp после сверенного ${base:0:7}:"
  git log --format='      %h %s' "$base..$MAIN_REF" -- "$mp" 2>/dev/null | head -5
  [ "$n" -gt 5 ] && echo "      … ещё $((n - 5))"
done

if [ "$drift_files" -eq 0 ]; then
  echo "  ✓ дрейфа нет — «наши» файлы сверены с текущим шаблоном"
else
  echo "  → $drift_files файл(ов), $drift_commits несверенных коммит(ов). Это НЕ ошибка"
  echo "    регенерации: решить по каждому, переносить ли правку (UPDATE.md, раздел"
  echo "    «Если upstream сломал наш файл»). Сверка: git diff $MAIN_REF -- <файл>"
  echo "    Сверил → обнови SHA в $BASELINE_FILE."
fi

echo
echo "=== Готово. Проверь git status / git diff, затем закоммить. ==="
echo "Полный цикл обновления — UPDATE.md."
