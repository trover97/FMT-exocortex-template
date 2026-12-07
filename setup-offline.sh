#!/bin/bash
# setup-offline.sh — установка IWE-шаблона под Qwen Code (macOS / zsh / offline).
#
# СОХРАНЯЕТ ОРИГИНАЛЬНУЮ АРХИТЕКТУРУ IWE:
#   workspace = ВНЕШНЯЯ папка (например ~/IWE), FMT-репо лежит ВНУТРИ неё
#   (~/IWE/FMT-exocortex-template/). Установка разворачивает файлы из FMT в
#   workspace — ровно как оригинальный setup.sh. FMT остаётся чистым upstream'ом.
#
# Раскладка после установки:
#   ~/IWE/                              ← workspace (IWE_ROOT / IWE_WORKSPACE)
#   ├── FMT-exocortex-template/         ← этот репозиторий (source, обновляемый)
#   ├── QWEN.md                         ← развёрнут из FMT (подставлены пути)
#   ├── .qwen/                          ← развёрнут из FMT (settings, hooks, skills...)
#   ├── .iwe-runtime/                   ← сгенерирован build-runtime.sh
#   ├── .mcp.json, params.yaml          ← развёрнуты из FMT
#   ├── memory/                         ← симлинк на ~/.qwen/projects/<proj>/memory
#   └── DS-strategy/                    ← governance-репо из seed/strategy
#
# Отличия от оригинального setup.sh:
#   - offline: без gh/curl/cloud/OAuth/DataPolicy
#   - без планировщика (launchd) — роли запускаются вручную (MANUAL-JOBS.md)
#   - macOS: BSD sed, env-переменные в ~/.zshenv (zsh) и ~/.bashrc
#   - агент Qwen Code (qwen) вместо Claude Code
#   - память: нативный симлинк (формула каталога — только в scripts/link-memory.sh)
#
# Запуск (ИЗ каталога FMT-репо, после распаковки архива в ~/IWE/FMT-exocortex-template):
#   bash setup-offline.sh
#   bash setup-offline.sh --yes        # значения по умолчанию, без вопросов
#   bash setup-offline.sh --dry-run    # показать план без изменений
#
set -euo pipefail

TEMPLATE_DIR="$(cd "$(dirname "$0")" && pwd)"
AUTO_YES=false
DRY_RUN=false
for arg in "$@"; do
  case "$arg" in
    --yes)     AUTO_YES=true ;;
    --dry-run) DRY_RUN=true ;;
    --help|-h) sed -n '2,38p' "$0"; exit 0 ;;
  esac
done

# --- BSD sed (macOS) ---
# sed -i на BSD требует пустого аргумента-суффикса; GNU-форма падает.
if sed --version >/dev/null 2>&1; then
  sed_inplace() { sed -i "$@"; }          # GNU sed (если пользователь поставил через brew)
else
  sed_inplace() { sed -i '' "$@"; }       # BSD sed (штатный macOS)
fi

echo "=== IWE offline setup (Qwen Code / macOS / zsh) ==="
echo

# --- Параметры ---
DEFAULT_WORKSPACE="$(dirname "$TEMPLATE_DIR")"   # родитель FMT-репо = workspace
DEFAULT_GOVERNANCE="${IWE_GOVERNANCE_REPO:-DS-strategy}"   # имя governance-репо из среды, если задано
if $AUTO_YES; then
  WORKSPACE_DIR="$DEFAULT_WORKSPACE"
  GOVERNANCE_REPO="$DEFAULT_GOVERNANCE"
  GITHUB_USER="local"
else
  read -rp "Workspace (внешняя папка IWE) [$DEFAULT_WORKSPACE]: " WORKSPACE_DIR
  WORKSPACE_DIR="${WORKSPACE_DIR:-$DEFAULT_WORKSPACE}"
  read -rp "Governance-репо (личный хаб) [$DEFAULT_GOVERNANCE]: " GOVERNANCE_REPO
  GOVERNANCE_REPO="${GOVERNANCE_REPO:-$DEFAULT_GOVERNANCE}"
  read -rp "GitHub username (offline — можно 'local') [local]: " GITHUB_USER
  GITHUB_USER="${GITHUB_USER:-local}"
fi
WORKSPACE_DIR="${WORKSPACE_DIR/#\~/$HOME}"

HOME_DIR="$HOME"
QWEN_PATH="$(command -v qwen 2>/dev/null || echo 'qwen')"
ENV_FILE="$WORKSPACE_DIR/.exocortex.env"
IWE_RUNTIME_PATH="$WORKSPACE_DIR/.iwe-runtime"

# --- Каталог памяти Qwen Code ---
# Формула живёт ТОЛЬКО в scripts/link-memory.sh (правило A14): POSIX-санитизация
# без приведения к нижнему регистру, корень — ближайший предок с .git.
# База: QWEN_CODE_MEMORY_BASE_DIR → QWEN_RUNTIME_DIR → QWEN_HOME → ~/.qwen.
QWEN_PROJECT_ID="$(bash "$TEMPLATE_DIR/scripts/link-memory.sh" --workspace "$WORKSPACE_DIR" --print-id)"
CLAUDE_PROJECT_SLUG="$QWEN_PROJECT_ID"   # для {{CLAUDE_PROJECT_SLUG}} в шаблоне
QWEN_MEMORY_DIR="$(bash "$TEMPLATE_DIR/scripts/link-memory.sh" --workspace "$WORKSPACE_DIR" --print-target)"

echo
echo "  Workspace:        $WORKSPACE_DIR"
echo "  FMT (template):   $TEMPLATE_DIR"
echo "  Home:             $HOME_DIR"
echo "  Governance repo:  $GOVERNANCE_REPO"
echo "  qwen CLI:         $QWEN_PATH"
echo "  Memory dir:       $QWEN_MEMORY_DIR"
echo

if ! $AUTO_YES && ! $DRY_RUN; then
  read -rp "Продолжить установку? (y/n) " ans
  case "$ans" in y|Y) ;; *) echo "Отменено."; exit 0 ;; esac
fi

run() { if $DRY_RUN; then echo "  [dry-run] $*"; else eval "$@"; fi; }

# --- Пред-проверки инструментов (offline: только сообщаем, не скачиваем) ---
echo "[0a] Проверка инструментов..."
missing=()
for tool in git python3 jq; do
  command -v "$tool" >/dev/null 2>&1 || missing+=("$tool")
done
if [ ${#missing[@]} -gt 0 ]; then
  echo "  ⚠ не найдены: ${missing[*]}"
  for t in "${missing[@]}"; do
    case "$t" in
      jq)      echo "    jq нужен хукам защиты секретов; без него защита выключается с предупреждением (MANUAL-JOBS.md)." ;;
      python3) echo "    python3 нужен правилам и проверкам; поставь Xcode Command Line Tools: xcode-select --install" ;;
      git)     echo "    git нужен для обновления ветки и локального governance-репо." ;;
    esac
  done
else
  echo "  ○ git, python3, jq на месте"
fi
command -v qwen >/dev/null 2>&1 || echo "  ⚠ qwen не найден в PATH — поставь Qwen Code (npm i -g @qwen-code/qwen-code) до запуска агента"

# --- .exocortex.env (минимальный, offline) ---
# Values are quoted: the manual role scripts `source` this file, and a profile
# path with a space would otherwise run its tail as a command (upstream issue #781).
echo "[0] Запись .exocortex.env..."
if ! $DRY_RUN; then
  mkdir -p "$WORKSPACE_DIR"
  cat > "$ENV_FILE" <<ENVEOF
# IWE offline config (macOS / Qwen Code). Generated by setup-offline.sh.
HOME_DIR="$HOME_DIR"
WORKSPACE_DIR="$WORKSPACE_DIR"
CLAUDE_PATH="$QWEN_PATH"
CLAUDE_PROJECT_SLUG="$CLAUDE_PROJECT_SLUG"
TIMEZONE_HOUR=4
TIMEZONE_DESC=offline
GITHUB_USER="$GITHUB_USER"
GOVERNANCE_REPO="$GOVERNANCE_REPO"
IWE_TEMPLATE="$TEMPLATE_DIR"
IWE_RUNTIME="$IWE_RUNTIME_PATH"
ENVEOF
  chmod 600 "$ENV_FILE"
  echo "  ✓ $ENV_FILE"
fi

# --- [1] Сгенерировать runtime (.iwe-runtime/) ---
echo "[1] Building generated runtime (.iwe-runtime/)..."
if [ -f "$TEMPLATE_DIR/setup/build-runtime.sh" ]; then
  if $DRY_RUN; then
    bash "$TEMPLATE_DIR/setup/build-runtime.sh" --dry-run --workspace "$WORKSPACE_DIR" --env-file "$ENV_FILE" 2>&1 | sed 's/^/  /' || true
  else
    bash "$TEMPLATE_DIR/setup/build-runtime.sh" --workspace "$WORKSPACE_DIR" --env-file "$ENV_FILE" 2>&1 | sed 's/^/  /' || \
      echo "  ⚠ build-runtime завершился с ошибкой — роли можно собрать позже; основная установка продолжается"
  fi
fi

# --- [2] QWEN.md → workspace (с подстановкой) ---
echo "[2] Installing QWEN.md..."
if ! $DRY_RUN; then
  cp "$TEMPLATE_DIR/QWEN.md" "$WORKSPACE_DIR/QWEN.md"
  sed_inplace \
    -e "s|{{HOME_DIR}}|$HOME_DIR|g" \
    -e "s|{{WORKSPACE_DIR}}|$WORKSPACE_DIR|g" \
    -e "s|{{GOVERNANCE_REPO}}|$GOVERNANCE_REPO|g" \
    -e "s|{{STRATEGY_REPO}}|$GOVERNANCE_REPO|g" \
    -e "s|{{GITHUB_USER}}|$GITHUB_USER|g" \
    -e "s|{{CLAUDE_PROJECT_SLUG}}|$CLAUDE_PROJECT_SLUG|g" \
    -e "s|{{IWE_TEMPLATE}}|$TEMPLATE_DIR|g" \
    -e "s|{{IWE_RUNTIME}}|$IWE_RUNTIME_PATH|g" \
    "$WORKSPACE_DIR/QWEN.md"
  cp "$WORKSPACE_DIR/QWEN.md" "$WORKSPACE_DIR/.qwen.md.base"
  echo "  ✓ $WORKSPACE_DIR/QWEN.md (+ .qwen.md.base)"
fi

# --- [3] memory → ~/.qwen/projects/<proj>/memory + symlink workspace/memory ---
echo "[3] Installing memory..."
if ! $DRY_RUN; then
  mkdir -p "$QWEN_MEMORY_DIR"
  # Рекурсивно, а не glob верхнего уровня: в memory/ есть вложенные пути
  # (memory/reference/agent-core.md, на него ссылается QWEN.md), glob их не видел
  # (апстрим issue #1105, setup.sh; найдено циклом 13). Семантика прежняя: файл
  # шаблона кладётся поверх.
  while IFS= read -r -d '' f; do
    rel="${f#"$TEMPLATE_DIR"/memory/}"
    mkdir -p "$QWEN_MEMORY_DIR/$(dirname "$rel")"
    cp "$f" "$QWEN_MEMORY_DIR/$rel"
  done < <(find "$TEMPLATE_DIR/memory" -type f \( -name '*.md' -o -name '*.yaml' -o -name '*.yml' \) -print0)
  echo "  ✓ memory → $QWEN_MEMORY_DIR"
  # Связать workspace/memory с каталогом памяти qwen (нативный симлинк).
  # Логика вынесена в scripts/link-memory.sh (его же можно запускать вручную).
  if [ -e "$WORKSPACE_DIR/memory" ] && [ ! -L "$WORKSPACE_DIR/memory" ]; then
    echo "  ○ $WORKSPACE_DIR/memory уже существует (не ссылка)."
    echo "    Чтобы заменить настоящей ссылкой: bash \"$TEMPLATE_DIR/scripts/link-memory.sh\" --workspace \"$WORKSPACE_DIR\" --force"
  else
    bash "$TEMPLATE_DIR/scripts/link-memory.sh" --workspace "$WORKSPACE_DIR" 2>&1 | sed 's/^/  /' || true
  fi
fi

# --- [4] .qwen/ → workspace (settings, hooks, skills, rules, rules-lazy, lib, config, detectors, scripts, agents, styles, templates, bin) ---
echo "[4] Installing .qwen/ → workspace..."
if ! $DRY_RUN; then
  mkdir -p "$WORKSPACE_DIR/.qwen"
  for subdir in skills hooks rules rules-lazy lib config detectors scripts agents styles templates bin; do
    if [ -d "$TEMPLATE_DIR/.qwen/$subdir" ]; then
      cp -r "$TEMPLATE_DIR/.qwen/$subdir" "$WORKSPACE_DIR/.qwen/"
      [ "$subdir" = bin ] && chmod +x "$WORKSPACE_DIR/.qwen/bin/"* 2>/dev/null || true
      echo "  ✓ .qwen/$subdir/"
    fi
  done
  [ -f "$TEMPLATE_DIR/.qwen/settings.json" ] && cp "$TEMPLATE_DIR/.qwen/settings.json" "$WORKSPACE_DIR/.qwen/settings.json" && echo "  ✓ .qwen/settings.json"
  [ -f "$TEMPLATE_DIR/.qwen/settings.local.json" ] && cp "$TEMPLATE_DIR/.qwen/settings.local.json" "$WORKSPACE_DIR/.qwen/settings.local.json" && echo "  ✓ .qwen/settings.local.json"
  for f in "$TEMPLATE_DIR/.qwen/"*.yaml "$TEMPLATE_DIR/.qwen/"*.yml "$TEMPLATE_DIR/.qwen/"*.example; do
    [ -f "$f" ] || continue
    name="$(basename "$f")"
    cp "$f" "$WORKSPACE_DIR/.qwen/$name"
    echo "  ✓ .qwen/$name"
  done
fi

# --- [4c] .mcp.json → workspace ---
echo "[4c] Installing .mcp.json (offline — пустой)..."
if ! $DRY_RUN; then
  [ -f "$TEMPLATE_DIR/.mcp.json" ] && cp "$TEMPLATE_DIR/.mcp.json" "$WORKSPACE_DIR/.mcp.json" && echo "  ✓ .mcp.json"
fi

# --- [4d] IWE env-переменные (~/.zshenv и ~/.bashrc) ---
echo "[4d] Installing IWE environment variables..."
if [ -f "$TEMPLATE_DIR/setup/install-iwe-paths.sh" ]; then
  if $DRY_RUN; then
    bash "$TEMPLATE_DIR/setup/install-iwe-paths.sh" --workspace "$WORKSPACE_DIR" --governance "$GOVERNANCE_REPO" --dry-run 2>&1 | sed 's/^/  /' || true
  else
    bash "$TEMPLATE_DIR/setup/install-iwe-paths.sh" --workspace "$WORKSPACE_DIR" --governance "$GOVERNANCE_REPO" 2>&1 | sed 's/^/  /' || true
    echo "  ℹ  Перезапусти терминал или: source ~/.zshenv"
  fi
fi

# --- [4e] Проверка, что в ~/.qwen/.env заданы offline-выключатели ---
# Ветка не пишет пользовательский .env: там могут быть ключи API.
# Проверяем только наличие строк, значения не печатаем (см. MANUAL-JOBS.md).
echo "[4e] Offline-выключатели в ~/.qwen/.env (ручной шаг)..."
QWEN_ENV="$HOME/.qwen/.env"
if [ -f "$QWEN_ENV" ] && grep -q 'QWEN_CODE_MODELS_DEV' "$QWEN_ENV" 2>/dev/null; then
  echo "  ○ ~/.qwen/.env уже содержит offline-переменные"
else
  echo "  ⚠ добавь в ~/.qwen/.env три строки (MANUAL-JOBS.md, раздел «Запрет интернета»):"
  echo "      QWEN_USAGE_STATISTICS_ENABLED=0"
  echo "      QWEN_CODE_MODELS_DEV=off"
  echo "      QWEN_CODE_DISABLE_PRECONNECT=1"
  echo "    Важно: без пользовательского ~/.qwen/settings.json выключатель models.dev"
  echo "    из проектного слоя не действует (Qwen v0.27.x игнорирует его в Workspace)."
fi

# --- [5] Роли: планировщик недоступен ---
echo "[5] Роли (автоматизация)... пропущено (нет планировщика)."
echo "  Роли запускаются ВРУЧНУЮ — см. $TEMPLATE_DIR/MANUAL-JOBS.md"

# --- [6] DS-strategy из seed/strategy (локальный git, без gh) ---
echo "[6] Setting up $GOVERNANCE_REPO..."
MY_STRATEGY_DIR="$WORKSPACE_DIR/$GOVERNANCE_REPO"
STRATEGY_TEMPLATE="$TEMPLATE_DIR/seed/strategy"
if [ -d "$MY_STRATEGY_DIR/.git" ]; then
  echo "  ○ $GOVERNANCE_REPO уже существует (git) — пропуск"
elif $DRY_RUN; then
  echo "  [dry-run] создал бы $MY_STRATEGY_DIR из seed/strategy + git init (локально)"
elif [ -d "$STRATEGY_TEMPLATE" ]; then
  cp -r "$STRATEGY_TEMPLATE" "$MY_STRATEGY_DIR"
  ( cd "$MY_STRATEGY_DIR" && git init -q && git add -A && git -c user.email=local@iwe -c user.name=IWE commit -qm "Initial exocortex: $GOVERNANCE_REPO governance hub" )
  echo "  ✓ $MY_STRATEGY_DIR (локальный git, без remote)"
else
  echo "  ⚠ seed/strategy не найден — пропуск"
fi

# --- [7] Base repos (FPF, SPF): offline — вручную ---
echo "[7] Base repos (FPF, SPF)... пропущено (offline)."
echo "  Если нужны — перенеси FPF/ и SPF/ в $WORKSPACE_DIR/ вручную (архив)."

echo
echo "=== Готово ==="
echo "Дальше:"
echo "  1. source ~/.zshenv"
echo "  2. cd \"$WORKSPACE_DIR\"     # workspace, НЕ каталог FMT"
echo "  3. qwen                       # запустить агента из workspace"
echo
echo "Каталог памяти Qwen (вычислен): $QWEN_MEMORY_DIR"
echo "  Проверь после первого запуска qwen:  ls ~/.qwen/projects/"
echo "  Если qwen создал каталог с ДРУГИМ именем — запусти scripts/link-memory.sh --force"
echo "  (он пересчитает цель по фактическим правилам Qwen; копировать память руками не нужно)."
echo
echo "Перенос своих знаний (архив РП, паки, память) — см. $TEMPLATE_DIR/MIGRATION.md"
