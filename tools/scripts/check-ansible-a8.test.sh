#!/usr/bin/env bash
# check-ansible-a8.test.sh — прогін інваріантів ролі A8 на синтетичних деревах.
#
# Кожен тест будує мінімальне дерево `infra/ansible/…` у тимчасовій теці й
# перевіряє, що скрипт розрізняє здоровий і зламаний варіант. Мутаційна
# частина в кінці: ламаємо чинну роль у репозиторії (копією, не на місці) —
# скрипт МУСИТЬ почервоніти на кожній із трьох вад. Тест, що лишається
# зеленим на зламаному вході, доводить лише власну присутність.
#
# Запуск: tools/scripts/check-ansible-a8.test.sh
set -euo pipefail

SCRIPT="$(cd "$(dirname "$0")" && pwd)/check-ansible-a8.sh"
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
fail=0
tmproot="$(mktemp -d)"
trap 'rm -rf "$tmproot"' EXIT

# Будує дерево: $1 — тека, $2 — вміст a8.yml, $3 — вміст tasks/main.yml.
make_tree() {
  local dir="$1"
  mkdir -p "$dir/infra/ansible/roles/a8/tasks" "$dir/infra/ansible/roles/a8/files" "$dir/infra/docker"
  printf '%s\n' "$2" >"$dir/infra/ansible/a8.yml"
  printf '%s\n' "$3" >"$dir/infra/ansible/roles/a8/tasks/main.yml"
  # Мінімальна узгоджена пара для інваріанта 9: без Dockerfile'ів він
  # червоніє (fail closed), а ці дерева перевіряють інші інваріанти.
  printf '%s\n' 'FROM python:3.12-slim-bookworm AS runner' \
    'RUN apt-get update && apt-get install -y --no-install-recommends \' \
    '    libgl1 \' '    && rm -rf /var/lib/apt/lists/*' >"$dir/infra/docker/cad-worker.Dockerfile"
  printf '%s\n' 'FROM node:22' 'RUN apt-get update \' \
    ' && apt-get install -y --no-install-recommends libgl1 \' \
    ' && rm -rf /var/lib/apt/lists/*' 'LABEL hart.keep=true' >"$dir/infra/ansible/roles/a8/files/agent.Dockerfile"
  # Мінімальна пара для інваріанта 10: збірка з мережею хоста й обгортка без
  # --network. Без них він червоніє (fail closed), як і інваріант 9.
  mkdir -p "$dir/infra/ansible/roles/a8/templates" "$dir/infra/ansible/roles/a8/defaults"
  printf '%s\n' "$BUILD_OK" >"$dir/infra/ansible/roles/a8/tasks/image.yml"
  printf '%s\n' "$RUNNER_TASK_OK" >"$dir/infra/ansible/roles/a8/tasks/runner.yml"
  printf '%s\n' "$RUNNER_OK" >"$dir/infra/ansible/roles/a8/templates/a8-run-agent.sh.j2"
  printf '%s\n' 'a8_egress_bridge: docker0' 'a8_egress_probe_host: deb.debian.org' 'a8_egress_allowed_probe_host: github.com' 'a8_egress_domains:' \
    '  - github.com # git' '  - oauth2.googleapis.com # agy' '  - lh3.googleusercontent.com # agy' >"$dir/infra/ansible/roles/a8/defaults/main.yml"
  # Мінімальний живий вимір фільтра для інваріанта 13: без нього він червоніє.
  printf '%s\n' "$VERIFY_OK" >"$dir/infra/ansible/roles/a8/tasks/verify.yml"
  printf '%s\n' "$DOCKER_TASK_OK" >"$dir/infra/ansible/roles/a8/tasks/docker.yml"
  # Мінімальна пара для інваріанта 11: крок CI з extras і `uv sync` агента.
  mkdir -p "$dir/.github/workflows"
  printf '%s\n' "$CI_OK" >"$dir/.github/workflows/ci.yml"
  printf '%s\n' "$DEPS_OK" >"$dir/infra/ansible/roles/a8/tasks/deps.yml"
  # Мінімальна трійка для інваріанта 14: юніти prune з ролі, фільтр мітки, задача.
  printf '%s\n' "$PRUNE_SVC_OK" >"$dir/infra/ansible/roles/a8/templates/docker-prune.service.j2"
  printf '%s\n' '[Timer]' 'OnCalendar=Sun *-*-* 04:00:00' >"$dir/infra/ansible/roles/a8/templates/docker-prune.timer.j2"
  printf '%s\n' "$PRUNE_TASK_OK" >"$dir/infra/ansible/roles/a8/tasks/prune.yml"
}

PRUNE_SVC_OK='[Service]
Type=oneshot
ExecStart=/usr/bin/docker system prune -af --filter "until=168h" --filter "label!=hart.keep=true"'

PRUNE_TASK_OK='---
- name: Install docker prune service and timer
  ansible.builtin.template:
    src: "{{ item }}.j2"
    dest: "/etc/systemd/system/{{ item }}"
  loop:
    - docker-prune.service
    - docker-prune.timer'

# Дерево для інваріанта 14: здорова роль, у якій замінено юніт prune ($2),
# Dockerfile агента ($3) і/або задачу prune ($4). Порожній аргумент — лишити здоровим.
make_prune_tree() {
  make_tree "$1" "$PLAY_OK" "$TASKS_OK"
  [[ -n "${2:-}" ]] && printf '%s\n' "$2" >"$1/infra/ansible/roles/a8/templates/docker-prune.service.j2"
  [[ -n "${3:-}" ]] && printf '%s\n' "$3" >"$1/infra/ansible/roles/a8/files/agent.Dockerfile"
  [[ -n "${4:-}" ]] && printf '%s\n' "$4" >"$1/infra/ansible/roles/a8/tasks/prune.yml"
  return 0
}

CI_OK='jobs:
  python:
    steps:
      - name: Install deps
        run: uv sync --extra dev
      - name: Test
        run: uv run pytest'

# Фікстура — heredoc, а не рядок в одинарних лапках: умови V20d/V20e самі мають '…'.
VERIFY_OK="$(cat <<'YAML'
---
- name: V20a — agent probe
  ansible.builtin.command:
    argv:
      - /usr/local/bin/a8-run-agent
      - /home/agent/hart
      - bash
      - -c
      - &a8_egress_probe |
        echo @@PROBE_START@@
        getent ahostsv4 {{ a8_egress_probe_host }} && echo @@DNS4_OK@@ @@IP=1@@ || echo @@DNS4_FAIL@@
        echo @@EGRESS_REACHED@@ @@EGRESS_BLOCKED@@
        getent ahostsv4 {{ a8_egress_allowed_probe_host }} && echo @@ALLOWED_REACHED@@
        echo @@NO_GLOBAL_IPV6@@
  register: a8_v_egress_agent
  when: (a8_egress_enabled | bool) and (a8_egress_enforce | bool)

- name: V20b — control
  ansible.builtin.command:
    argv:
      - docker
      - run
      - --network
      - host
      - hart-agent:test
      - bash
      - -c
      - *a8_egress_probe
  register: a8_v_egress_ctl
  vars:
    a8_egress_probe_host: "{{ a8_v_egress_probe_ip }}"
  when: (a8_egress_enabled | bool) and (a8_egress_enforce | bool)

- name: V20c — ipset
  ansible.builtin.command:
    argv: [ipset, test, a8_egress, 1.1.1.1]
  register: a8_v_egress_inset
  when: (a8_egress_enabled | bool) and (a8_egress_enforce | bool)

- name: V20d — valid
  ansible.builtin.assert:
    that:
      - "'@@EGRESS_REACHED@@' in a8_v_egress_ctl.stdout"
      - a8_v_egress_inset.rc != 0
  when: (a8_egress_enabled | bool) and (a8_egress_enforce | bool)

- name: V20e — agent
  ansible.builtin.assert:
    that:
      - "'@@PROBE_START@@' in a8_v_egress_agent.stdout"
      - "'@@DNS4_OK@@' in a8_v_egress_agent.stdout"
      - "'@@EGRESS_BLOCKED@@' in a8_v_egress_agent.stdout"
      - "'@@EGRESS_REACHED@@' not in a8_v_egress_agent.stdout"
      - "'@@ALLOWED_REACHED@@' in a8_v_egress_agent.stdout"
      - "'@@NO_GLOBAL_IPV6@@' in a8_v_egress_agent.stdout"
  when: (a8_egress_enabled | bool) and (a8_egress_enforce | bool)
YAML
)"

DOCKER_TASK_OK='---
- name: Configure docker daemon options
  ansible.builtin.template:
    src: daemon.json.j2
    dest: /etc/docker/daemon.json'

DEPS_OK='---
- name: Install worker deps
  ansible.builtin.command:
    argv:
      - bash
      - -c
      - cd workers/cad && uv sync --extra dev'

# Дерево для інваріанта 11: здорова роль, у якій замінено задачу залежностей
# ($2) і/або ci.yml ($3). Порожній аргумент — лишити здоровим.
make_uv_tree() {
  make_tree "$1" "$PLAY_OK" "$TASKS_OK"
  [[ -n "${2:-}" ]] && printf '%s\n' "$2" >"$1/infra/ansible/roles/a8/tasks/deps.yml"
  [[ -n "${3:-}" ]] && printf '%s\n' "$3" >"$1/.github/workflows/ci.yml"
  return 0
}
deps_with() { # deps_with <команда uv> — задача залежностей із цією командою
  printf '%s\n' '---' '- name: Install worker deps' '  ansible.builtin.command:' '    argv:' \
    '      - bash' '      - -c' "      - cd workers/cad && $1"
}

BUILD_OK='---
- name: Build the agent image
  ansible.builtin.command: >-
    docker build
    --network host
    -t hart-agent:test /etc/a8/image'

RUNNER_TASK_OK='---
- name: Install agent container runner
  ansible.builtin.template:
    src: a8-run-agent.sh.j2
    dest: /usr/local/bin/a8-run-agent'

RUNNER_OK='#!/usr/bin/env bash
/usr/local/bin/a8-guard check-run >&2
OPT_ARGS=()
case "${A8_EXECUTOR:-claude}" in
  claude)
    [[ -n "${CLAUDE_CODE_OAUTH_TOKEN:-}" ]] && OPT_ARGS+=(-e CLAUDE_CODE_OAUTH_TOKEN)
    ;;
  gemini)
    if [[ -n "${CLAUDE_CODE_OAUTH_TOKEN:-}" ]]; then
      exit 2
    fi
    OPT_ARGS+=(-v "$A8_AGY_HOME:{{ a8_container_home }}/.gemini")
    ;;
esac
exec docker run --rm \
  -w "$1" \
  hart-agent:test "$@"'

# Дерево для інваріанта 10: здорова роль, у якій замінено збірку ($2), обгортку
# ($3) і/або daemon.json.j2 ($4). Порожній аргумент — лишити здорову.
make_net_tree() {
  make_tree "$1" "$PLAY_OK" "$TASKS_OK"
  [[ -n "${2:-}" ]] && printf '%s\n' "$2" >"$1/infra/ansible/roles/a8/tasks/image.yml"
  [[ -n "${3:-}" ]] && printf '%s\n' "$3" >"$1/infra/ansible/roles/a8/templates/a8-run-agent.sh.j2"
  [[ -n "${4:-}" ]] && printf '%s\n' "$4" >"$1/infra/ansible/roles/a8/templates/daemon.json.j2"
  return 0
}

# $4 (необов'язковий) — підрядок очікуваного порушення. З ним тест вимагає, щоб
# порушення було рівно одне і саме це: код 1 з будь-якої іншої причини (синтаксис,
# сусідній інваріант) інакше зараховувався б як успіх (знайшов рецензент agy,
# Gemini 3.8 Flash, PR #147).
assert_exit() {
  local name="$1" expected="$2" dir="$3" want="${4:-}"
  local actual=0
  ROOT="$dir" "$SCRIPT" >"$tmproot/out" 2>&1 || actual=$?
  if [[ -n "$want" ]] && ! { grep -qF -- "порушено (1):" "$tmproot/out" && grep -qF -- "$want" "$tmproot/out"; }; then
    echo "✗ $name — очікував рівно одне порушення «$want»"
    sed 's/^/    /' "$tmproot/out"
    fail=1
  elif [[ "$actual" -eq "$expected" ]]; then
    echo "✓ $name"
  else
    echo "✗ $name — очікував exit $expected, отримав $actual"
    sed 's/^/    /' "$tmproot/out"
    fail=1
  fi
}

PLAY_OK='---
- name: p
  hosts: a8
  vars:
    ansible_shell_executable: /bin/bash
  roles:
    - role: a8'

PLAY_NO_BASH='---
- name: p
  hosts: a8
  roles:
    - role: a8'

TASKS_OK='---
- name: include verify
  ansible.builtin.include_tasks:
    file: verify.yml
    apply:
      tags: [verify]
  tags: [verify, never]

- name: probe
  ansible.builtin.shell: |
    set -o pipefail
    echo hi | cat

- name: container
  ansible.builtin.command:
    argv:
      - /usr/local/bin/a8-run-agent
      - /home/agent/hart
      - bash
      - -c
      - printenv HOME'

# Тест 1 — здорове дерево → 0.
make_tree "$tmproot/ok" "$PLAY_OK" "$TASKS_OK"
assert_exit "здорова роль → 0" 0 "$tmproot/ok"

# ─── Інваріант 19 — креденшали двох виконавців не перетинаються ────────────
# Здорова роль ($RUNNER_OK) — 0; кожна зламана половина — рівно одне порушення.
runner_tree() { # runner_tree <тека> <обгортка>
  make_tree "$1" "$PLAY_OK" "$TASKS_OK"
  printf '%s\n' "$2" >"$1/infra/ansible/roles/a8/templates/a8-run-agent.sh.j2"
}
runner_tree "$tmproot/x16a" "$RUNNER_OK"
assert_exit "19: обгортка з гілками claude/gemini → 0" 0 "$tmproot/x16a"
runner_tree "$tmproot/x16b" "${RUNNER_OK/case \"\$\{A8_EXECUTOR:-claude\}\" in/OPT_ARGS+=(-v \"\$A8_AGY_HOME:/h/.gemini\")
case \"\$\{A8_EXECUTOR:-claude\}\" in}"
assert_exit "19: тека agy монтується поза гілкою gemini → 1" 1 "$tmproot/x16b" "монтує теку agy поза гілкою gemini"
runner_tree "$tmproot/x16c" "${RUNNER_OK/    OPT_ARGS+=(-v \"\$A8_AGY_HOME/    OPT_ARGS+=(-e CLAUDE_CODE_OAUTH_TOKEN)
    OPT_ARGS+=(-v \"\$A8_AGY_HOME}"
assert_exit "19: токен Claude у гілці gemini → 1" 1 "$tmproot/x16c" "передає CLAUDE_CODE_OAUTH_TOKEN поза гілкою claude"
runner_tree "$tmproot/x16d" "${RUNNER_OK/      exit 2
/      :
}"
assert_exit "19: gemini не відмовляє на токені Claude → 1" 1 "$tmproot/x16d" "не відмовляє, коли в середовищі є CLAUDE_CODE_OAUTH_TOKEN"
runner_tree "$tmproot/x16e" "${RUNNER_OK/  gemini)/  gemini-off)}"
# Тут порушень два: гілки немає, і монтування теки agy тепер поза нею.
assert_exit "19: немає гілки gemini → 1" 1 "$tmproot/x16e"
grep -qF "немає гілки gemini)" "$tmproot/out" ||
  { echo "✗ 19: немає порушення «немає гілки gemini)»"; sed 's/^/    /' "$tmproot/out"; fail=1; }
runner_tree "$tmproot/x16f" "$RUNNER_OK"
printf '%s\n' '- name: probe' '  ansible.builtin.command:' '    argv:' '      - docker' '      - run' '      - -v' \
  '      - "{{ a8_agy_config_dir }}:/root/.gemini"' >"$tmproot/x16f/infra/ansible/roles/a8/tasks/probe.yml"
assert_exit "19: задача ролі монтує теку agy повз обгортку (argv) → 1" 1 "$tmproot/x16f" "монтує в контейнер не обгортка"
runner_tree "$tmproot/x16g" "$RUNNER_OK"
printf '%s\n' '- name: probe' '  ansible.builtin.shell: docker run -v {{ a8_agy_config_dir }}:/x img true' \
  >"$tmproot/x16g/infra/ansible/roles/a8/tasks/probe.yml"
assert_exit "19: задача ролі монтує теку agy повз обгортку (рядок) → 1" 1 "$tmproot/x16g" "монтує в контейнер не обгортка"
runner_tree "$tmproot/x16h" "$RUNNER_OK"
printf '%s\n' 'a8_container_home: /home/agent/container-home' 'a8_agy_config_dir: /home/agent/container-home/gemini' \
  >>"$tmproot/x16h/infra/ansible/roles/a8/defaults/main.yml"
assert_exit "19: тека agy всередині container-home → 1" 1 "$tmproot/x16h" "a8_agy_config_dir (/home/agent/container-home/gemini) лежить у a8_container_home"
runner_tree "$tmproot/x16i" "$RUNNER_OK"
printf '%s\n' 'a8_container_home: /home/agent/container-home' 'a8_agy_config_dir: /home/agent/container-home2' \
  >>"$tmproot/x16i/infra/ansible/roles/a8/defaults/main.yml"
assert_exit "19: схожий префікс (container-home2) — не всередині → 0" 0 "$tmproot/x16i"
runner_tree "$tmproot/x16j" "$RUNNER_OK"
sed -i '/oauth2.googleapis.com/d' "$tmproot/x16j/infra/ansible/roles/a8/defaults/main.yml"
printf '%s\n' 'a8_agy_config_dir: /home/agent/.gemini' >>"$tmproot/x16j/infra/ansible/roles/a8/defaults/main.yml"
assert_exit "19д: смуга agy без oauth2.googleapis.com в allowlist → 1" 1 "$tmproot/x16j" "oauth2.googleapis.com немає в a8_egress_domains"
runner_tree "$tmproot/x16k" "$RUNNER_OK"
sed -i '/oauth2.googleapis.com/d' "$tmproot/x16k/infra/ansible/roles/a8/defaults/main.yml"
assert_exit "19д: без смуги agy oauth2 не вимагається → 0" 0 "$tmproot/x16k"
runner_tree "$tmproot/x16l" "$RUNNER_OK"
sed -i '/lh3.googleusercontent.com/d' "$tmproot/x16l/infra/ansible/roles/a8/defaults/main.yml"
assert_exit "19д: без смуги agy lh3 не вимагається → 0" 0 "$tmproot/x16l"
printf '%s\n' 'a8_agy_config_dir: /home/agent/.gemini' >>"$tmproot/x16l/infra/ansible/roles/a8/defaults/main.yml"
assert_exit "19д: смуга agy без lh3.googleusercontent.com в allowlist → 1" 1 "$tmproot/x16l" "lh3.googleusercontent.com немає в a8_egress_domains"

# Тест 2 — include_tasks у рядковій формі (вада 1, реальна: ok=2 у verify).
make_tree "$tmproot/inc" "$PLAY_OK" '---
- name: include verify
  ansible.builtin.include_tasks: verify.yml
  tags: [verify, never]'
assert_exit "include_tasks без apply → 1" 1 "$tmproot/inc"

# Тест 3 — pipefail без bash (вада 2, реальна: Illegal option -o pipefail).
make_tree "$tmproot/pf" "$PLAY_NO_BASH" '---
- name: probe
  ansible.builtin.shell: |
    set -o pipefail
    echo hi | cat'
assert_exit "pipefail без bash → 1" 1 "$tmproot/pf"

# Тест 4 — той самий pipefail, але задача несе власний executable → 0.
# Інваріант не має диктувати стиль: обидва способи задати bash допустимі.
make_tree "$tmproot/pfx" "$PLAY_NO_BASH" '---
- name: probe
  ansible.builtin.shell: |
    set -o pipefail
    echo hi | cat
  args:
    executable: /bin/bash'
assert_exit "pipefail із власним executable → 0" 0 "$tmproot/pfx"

# Тест 5 — виклик контейнера рядковою формою (вада 3, реальна: HOME=/home/agent).
make_tree "$tmproot/argv" "$PLAY_OK" '---
- name: container
  ansible.builtin.command: >-
    /usr/local/bin/a8-run-agent /home/agent/hart
    bash -c "echo $HOME"'
assert_exit "a8-run-agent без argv → 1" 1 "$tmproot/argv"

# Тест 6-bis — shell-змінна в зонді до контейнера (вада 4, реальна: $HOME
# у V6a давав /home/agent замість /home/agent/container-home).
make_tree "$tmproot/dollar" "$PLAY_OK" '---
- name: probe
  ansible.builtin.command:
    argv:
      - /usr/local/bin/a8-run-agent
      - /home/agent/hart
      - bash
      - -c
      - echo "HOME=$HOME"
  register: probe_out'
assert_exit "shell-змінна в зонді → 1" 1 "$tmproot/dollar"

# Тест 6-ter — той самий зонд без змінної: значення читається printenv,
# шлях підставляє Jinja. Має проходити.
make_tree "$tmproot/nodollar" "$PLAY_OK" '---
- name: probe
  ansible.builtin.command:
    argv:
      - /usr/local/bin/a8-run-agent
      - /home/agent/hart
      - bash
      - -c
      - |
        printenv HOME
        touch "/home/agent/container-home/.a8probe"
  register: probe_out'
assert_exit "зонд без змінних → 0" 0 "$tmproot/nodollar"

# Тест 6-quater — `$` ПІСЛЯ register: належить іншій задачі, не зонду.
make_tree "$tmproot/after" "$PLAY_OK" '---
- name: probe
  ansible.builtin.command:
    argv:
      - /usr/local/bin/a8-run-agent
      - /home/agent/hart
      - printenv
      - HOME
  register: probe_out

- name: host-side shell, змінні тут доречні
  ansible.builtin.shell: |
    tmp=$(mktemp -d)
    rm -rf "$tmp"'
assert_exit "змінна поза зондом → 0" 0 "$tmproot/after"

# Тест 6-quinquies — login-shell у зонді (вада 5, реальна: V10 падала, бо
# `bash -lc` перезадав PATH із /etc/profile і викинув node_modules/.bin).
make_tree "$tmproot/login" "$PLAY_OK" '---
- name: probe
  ansible.builtin.command:
    argv:
      - /usr/local/bin/a8-run-agent
      - /home/agent/hart
      - bash
      - -lc
      - command -v lefthook
  register: probe_out'
assert_exit "login-shell у зонді → 1" 1 "$tmproot/login"

# Той самий зонд без -l має проходити: перевіряємо саме прапорець, не bash.
make_tree "$tmproot/nologin" "$PLAY_OK" '---
- name: probe
  ansible.builtin.command:
    argv:
      - /usr/local/bin/a8-run-agent
      - /home/agent/hart
      - bash
      - -c
      - command -v lefthook
  register: probe_out'
assert_exit "той самий зонд без -l → 0" 0 "$tmproot/nologin"

# Тест 6-sexies — цитата команди в тексті помилки не є викликом.
make_tree "$tmproot/prose" "$PLAY_OK" '---
- name: assert something
  ansible.builtin.assert:
    that:
      - true
    fail_msg: >-
      Не знайдено. Перевір PATH самого контейнера:
      `a8-run-agent /home/agent/hart bash -c printenv | grep ^PATH=`.'
assert_exit "цитата команди в fail_msg → 0" 0 "$tmproot/prose"

# Тест 6 — згадка a8-run-agent у коментарі не є викликом.
make_tree "$tmproot/cmt" "$PLAY_OK" '---
- name: container
  # Запускаємо через a8-run-agent — єдине місце, де описано docker run.
  ansible.builtin.command:
    argv:
      - /usr/local/bin/a8-run-agent
      - /home/agent/hart'
assert_exit "a8-run-agent у коментарі → 0" 0 "$tmproot/cmt"

# ─── Інваріант 10: мережа збірки й мережа агента ───────────────────────────
# Збірка: реальна вада 2026-09-28 — без --network host примус egress різав
# apt-get у RUN-кроці, образу не ставало.
make_net_tree "$tmproot/n1" '---
- name: Build the agent image
  ansible.builtin.command: >-
    docker build
    -t hart-agent:test /etc/a8/image'
assert_exit "10: docker build без --network → 1" 1 "$tmproot/n1" "docker build без --network host"

make_net_tree "$tmproot/n2" '---
- name: Build the agent image
  ansible.builtin.command: docker build --network=host -t hart-agent:test /etc/a8/image'
assert_exit "10: --network=host одним словом → 0" 0 "$tmproot/n2"

make_net_tree "$tmproot/n3" '---
- name: Build the agent image
  ansible.builtin.command:
    argv:
      - docker
      - build
      - --network
      - host
      - -t
      - hart-agent:test
      - /etc/a8/image'
assert_exit "10: argv-форма з --network host → 0" 0 "$tmproot/n3"

make_net_tree "$tmproot/n4" '---
- name: Build the agent image
  ansible.builtin.command: >-
    docker build
    --network bridge
    -t hart-agent:test /etc/a8/image'
assert_exit "10: збірка з --network bridge → 1" 1 "$tmproot/n4" "docker build без --network host"

# Коментар і назва задачі — не прапорець.
make_net_tree "$tmproot/n5" '---
- name: Build the agent image with --network host
  # --network host тут потрібен, див. інваріант 10
  ansible.builtin.command: >-
    docker build
    -t hart-agent:test /etc/a8/image'
assert_exit "10: --network host лише в назві й коментарі → 1" 1 "$tmproot/n5" "docker build без --network host"

# Прапорець у сусідній команді того самого shell — не прапорець збірки.
make_net_tree "$tmproot/n6" '---
- name: Build the agent image
  ansible.builtin.shell: >-
    docker build -t hart-agent:test /etc/a8/image
    && docker image ls --network host'
assert_exit "10: --network host після && в іншій команді → 1" 1 "$tmproot/n6" "docker build без --network host"

make_net_tree "$tmproot/n7" '---
- name: Build the agent image
  ansible.builtin.command: docker buildx build -t hart-agent:test /etc/a8/image'
assert_exit "10: docker buildx build без --network → 1" 1 "$tmproot/n7" "docker build без --network host"

# Збірки немає зовсім — перевіряти нічого, і це червоне, а не зелене.
make_net_tree "$tmproot/n8" '---
- name: Nothing to build
  ansible.builtin.debug:
    msg: ok'
assert_exit "10: жодного docker build у задачах → 1" 1 "$tmproot/n8" "немає жодного 'docker build'"

# Обгортка: будь-яка мережа, не лише host. Мережа з `docker network create`
# має власний міст br-…, а правила примусу стоять на -i docker0.
make_net_tree "$tmproot/n9" '' '#!/usr/bin/env bash
exec docker run --rm \
  --network host \
  hart-agent:test "$@"'
assert_exit "10: обгортка з --network host → 1" 1 "$tmproot/n9" "шаблон чи файл ролі задає мережу контейнера"

make_net_tree "$tmproot/n10" '' '#!/usr/bin/env bash
exec docker run --rm --net=a8net hart-agent:test "$@"'
assert_exit "10: обгортка з --net=a8net → 1" 1 "$tmproot/n10" "шаблон чи файл ролі задає мережу контейнера"

make_net_tree "$tmproot/n11" '' '#!/usr/bin/env bash
OPT_ARGS=()
OPT_ARGS+=(--network a8net)
exec docker run --rm "${OPT_ARGS[@]}" hart-agent:test "$@"'
assert_exit "10: --network через масив прапорців → 1" 1 "$tmproot/n11" "шаблон чи файл ролі задає мережу контейнера"

# Пояснення в обох видах коментарів — не порушення; схожий прапорець — теж.
make_net_tree "$tmproot/n12" '' '#!/usr/bin/env bash
# --network тут НЕ ставимо: агент мусить іти через docker0
exec docker run --rm \
  `# без --network host — інакше агент поза egress-фільтром` \
  -e CURL_OPTS=--netrc \
  hart-agent:test "$@"'
assert_exit "10: --network у коментарях, --netrc у значенні → 0" 0 "$tmproot/n12"

make_net_tree "$tmproot/n13"
rm "$tmproot/n13/infra/ansible/roles/a8/templates/a8-run-agent.sh.j2"
assert_exit "10: обгортки немає → 1" 1 "$tmproot/n13" "немає обгортки"

make_net_tree "$tmproot/n14" '' '#!/usr/bin/env bash
# exec docker run — колись тут був
exec podman run --rm hart-agent:test "$@"'
assert_exit "10: в обгортці немає docker run → 1" 1 "$tmproot/n14" "не знайдено 'docker run'"

# Інший шаблон ролі (напр. тік) теж не задає мережу контейнера.
make_net_tree "$tmproot/n15"
printf '%s\n' '#!/usr/bin/env bash' 'docker run --rm --network host alpine true' \
  >"$tmproot/n15/infra/ansible/roles/a8/templates/a8-tick.sh.j2"
assert_exit "10: --network в іншому шаблоні ролі → 1" 1 "$tmproot/n15" "шаблон чи файл ролі задає мережу контейнера"

# Знахідки рецензії PR #147 (agy, Gemini 3.8 Flash) і звірки оркестратора.
# Повторений прапорець бере останнє значення.
make_net_tree "$tmproot/n16" '---
- name: Build the agent image
  ansible.builtin.command: >-
    docker build
    --network host
    --network bridge
    -t hart-agent:test /etc/a8/image'
assert_exit "10: --network host, потім --network bridge → 1" 1 "$tmproot/n16" "docker build без --network host"

make_net_tree "$tmproot/n17" '---
- name: Build the agent image
  ansible.builtin.command: >-
    docker build
    --network bridge
    --network host
    -t hart-agent:test /etc/a8/image'
assert_exit "10: останнім стоїть --network host → 0" 0 "$tmproot/n17"

# Задачі в підтеці tasks/ теж задачі ролі.
make_net_tree "$tmproot/n18"
mkdir -p "$tmproot/n18/infra/ansible/roles/a8/tasks/image"
printf '%s\n' '---' '- name: b' '  ansible.builtin.command: docker build -t x /y' \
  >"$tmproot/n18/infra/ansible/roles/a8/tasks/image/build.yml"
assert_exit "10: збірка без мережі в tasks/image/ → 1" 1 "$tmproot/n18" "docker build без --network host"

# `docker compose build` прапорця --network не має — описувати заново.
make_net_tree "$tmproot/n19" '---
- name: Build the agent image
  ansible.builtin.command: docker compose -f build.yml build'
assert_exit "10: docker compose build → 1" 1 "$tmproot/n19" "docker build без --network host"

# `;` без пробілу — частина значення, а не межа команди.
make_net_tree "$tmproot/n20" '---
- name: Build the agent image
  ansible.builtin.command: >-
    docker build
    --label d=a;b
    --network host
    -t hart-agent:test /etc/a8/image'
assert_exit "10: ; усередині значення перед --network host → 0" 0 "$tmproot/n20"

# Прапорець у значенні іншого прапорця — не прапорець збірки.
make_net_tree "$tmproot/n21" '---
- name: Build the agent image
  ansible.builtin.command: >-
    docker build
    --build-arg DUMMY=--network host
    -t hart-agent:test /etc/a8/image'
assert_exit "10: --network host як значення --build-arg → 1" 1 "$tmproot/n21" "docker build без --network host"

# bash склеює лапки й \ в одне слово.
make_net_tree "$tmproot/n22" '' '#!/usr/bin/env bash
exec docker run --rm --net""work=host hart-agent:test "$@"'
assert_exit "10: обгортка з --net\"\"work=host → 1" 1 "$tmproot/n22" "шаблон чи файл ролі задає мережу контейнера"

make_net_tree "$tmproot/n23" '' '#!/usr/bin/env bash
exec docker run --rm --net\work=host hart-agent:test "$@"'
assert_exit "10: обгортка з --net\\work=host → 1" 1 "$tmproot/n23" "шаблон чи файл ролі задає мережу контейнера"

# Jinja-коментар — пояснення, до docker не доходить.
make_net_tree "$tmproot/n24" '' '#!/usr/bin/env bash
{# без --network: агент мусить іти через docker0 #}
exec docker run --rm hart-agent:test "$@"'
assert_exit "10: --network у Jinja-коментарі → 0" 0 "$tmproot/n24"

# ` #` у лапках — не коментар; прапорець після нього діє.
make_net_tree "$tmproot/n25" '' '#!/usr/bin/env bash
exec docker run --rm \
  --label " #" --network host \
  hart-agent:test "$@"'
assert_exit "10: --network після \" #\" у лапках → 1" 1 "$tmproot/n25" "шаблон чи файл ролі задає мережу контейнера"

# Міст фільтра й міст docker.
DAEMON_BR0='{
  "bridge": "br0",
  "live-restore": true
}'
make_net_tree "$tmproot/n26" '' '' "$DAEMON_BR0"
assert_exit "10: daemon.json кладе контейнери на br0, фільтр на docker0 → 1" 1 "$tmproot/n26" "міст egress-фільтра"

make_net_tree "$tmproot/n27" '' '' "$DAEMON_BR0"
sed -i 's/^a8_egress_bridge: docker0$/a8_egress_bridge: br0/' "$tmproot/n27/infra/ansible/roles/a8/defaults/main.yml"
assert_exit "10: daemon.json і фільтр — обидва br0 → 0" 0 "$tmproot/n27"

make_net_tree "$tmproot/n28"
mkdir -p "$tmproot/n28/infra/ansible/group_vars"
printf '%s\n' 'a8_egress_bridge: br0' >"$tmproot/n28/infra/ansible/group_vars/a8.yml"
assert_exit "10: group_vars переносить фільтр з docker0 → 1" 1 "$tmproot/n28" "міст egress-фільтра"

make_net_tree "$tmproot/n29"
sed -i '/^a8_egress_bridge:/d' "$tmproot/n29/infra/ansible/roles/a8/defaults/main.yml"
assert_exit "10: a8_egress_bridge ніде не задано → 1" 1 "$tmproot/n29" "a8_egress_bridge не знайдено"

# Обгортку ставить не шаблон — перевірка шаблону нічого б не доводила.
make_net_tree "$tmproot/n30"
printf '%s\n' '---' '- name: Install agent container runner' '  ansible.builtin.copy:' \
  '    src: a8-run-agent.sh' '    dest: /usr/local/bin/a8-run-agent' \
  >"$tmproot/n30/infra/ansible/roles/a8/tasks/runner.yml"
assert_exit "10: обгортку ставить copy з files/ → 1" 1 "$tmproot/n30" "обгортку ставить не шаблон"

make_net_tree "$tmproot/n31"
rm "$tmproot/n31/infra/ansible/roles/a8/tasks/runner.yml"
assert_exit "10: немає задачі, що ставить обгортку → 1" 1 "$tmproot/n31" "не видно, звідки береться обгортка"

# Контрприклади окремої сесії Claude (PR #147, ліміт Opus в agy вичерпано).
# Блок `|`: кожен рядок — окрема команда; перевіряється кожна збірка, не остання.
make_net_tree "$tmproot/n32"
printf '%s\n' '---' '- name: Build all images' '  ansible.builtin.shell: |' \
  '    docker build -t pre-img:latest /etc/a8/pre' \
  '    docker build --network host -t hart-agent:test /etc/a8/image' \
  >"$tmproot/n32/infra/ansible/roles/a8/tasks/extra.yml"
assert_exit "10: дві збірки в shell: |, перша без мережі → 1" 1 "$tmproot/n32" "docker build без --network host"

# Той самий блок, обидві з мережею хоста — зелено.
make_net_tree "$tmproot/n33"
printf '%s\n' '---' '- name: Build all images' '  ansible.builtin.shell: |' \
  '    docker build --network host -t pre-img:latest /etc/a8/pre' \
  '    docker build --network host -t hart-agent:test /etc/a8/image' \
  >"$tmproot/n33/infra/ansible/roles/a8/tasks/extra.yml"
assert_exit "10: дві збірки в shell: |, обидві з мережею хоста → 0" 0 "$tmproot/n33"

# Шаблони в підтеках і файли ролі теж ідуть на хост.
make_net_tree "$tmproot/n34"
mkdir -p "$tmproot/n34/infra/ansible/roles/a8/templates/helpers"
printf '%s\n' '#!/usr/bin/env bash' 'exec docker run --rm --network host alpine true' \
  >"$tmproot/n34/infra/ansible/roles/a8/templates/helpers/diag.sh.j2"
assert_exit "10: --network у templates/helpers/ → 1" 1 "$tmproot/n34" "шаблон чи файл ролі задає мережу контейнера"

make_net_tree "$tmproot/n35"
printf '%s\n' '#!/usr/bin/env bash' 'exec docker run --rm --net=host alpine true' \
  >"$tmproot/n35/infra/ansible/roles/a8/files/diag.sh"
assert_exit "10: --net=host у files/ → 1" 1 "$tmproot/n35" "шаблон чи файл ролі задає мережу контейнера"

# Лапки YAML навколо значення — те саме значення.
make_net_tree "$tmproot/n36"
sed -i "s/^a8_egress_bridge: docker0$/a8_egress_bridge: 'docker0'/" "$tmproot/n36/infra/ansible/roles/a8/defaults/main.yml"
assert_exit "10: a8_egress_bridge: 'docker0' в одинарних лапках → 0" 0 "$tmproot/n36"

# host_vars перекриває defaults і group_vars.
make_net_tree "$tmproot/n37"
mkdir -p "$tmproot/n37/infra/ansible/host_vars"
printf '%s\n' 'a8_egress_bridge: br-custom' >"$tmproot/n37/infra/ansible/host_vars/a8.yml"
assert_exit "10: host_vars переносить фільтр на br-custom → 1" 1 "$tmproot/n37" "міст egress-фільтра (br-custom)"

# ─── Інваріант 11: uv sync агента = uv sync CI ──────────────────────────────
# Реальна вада 2026-09-29: голий `uv sync` у тіку й V18c — у контейнері немає
# pytest, V18e rc=2 «Failed to spawn: `pytest`».
make_uv_tree "$tmproot/u1" "$(deps_with 'uv sync')"
assert_exit "11: голий uv sync → 1" 1 "$tmproot/u1" "uv sync без '--extra dev'"

make_uv_tree "$tmproot/u2" "$(deps_with 'uv sync --quiet')"
assert_exit "11: uv sync --quiet без extra → 1" 1 "$tmproot/u2" "uv sync без '--extra dev'"

make_uv_tree "$tmproot/u3" "$(deps_with 'uv sync --extra=dev --quiet')"
assert_exit "11: --extra=dev одним словом → 0" 0 "$tmproot/u3"

make_uv_tree "$tmproot/u4" "$(deps_with 'uv sync --all-extras')"
assert_exit "11: --all-extras покриває dev → 0" 0 "$tmproot/u4"

make_uv_tree "$tmproot/u5" "$(deps_with 'uv sync --extra development')"
assert_exit "11: --extra development — не dev → 1" 1 "$tmproot/u5" "uv sync без '--extra dev'"

# Еталон — CI: нове extra в CI без правки ролі червонить.
make_uv_tree "$tmproot/u6" '' 'jobs:
  python:
    steps:
      - run: uv sync --extra dev --extra docs'
assert_exit "11: у CI нове extra docs, в агента немає → 1" 1 "$tmproot/u6" "uv sync без '--extra docs'"

make_uv_tree "$tmproot/u7" '' 'jobs:
  python:
    steps:
      - run: pip install -e .'
assert_exit "11: у CI немає команди uv sync → 1" 1 "$tmproot/u7" "немає команди 'uv sync"

make_uv_tree "$tmproot/u8" '---
- name: Nothing to install
  ansible.builtin.debug:
    msg: ok'
assert_exit "11: жодного uv sync у ролі → 1" 1 "$tmproot/u8" "не знайдено жодного 'uv sync'"

# Проза й коментарі командою не є.
make_uv_tree "$tmproot/u9"
printf '%s\n' '---' '- name: V18c — uv sync, then the registry test' '  # `uv sync` без dev колись падав' \
  '  ansible.builtin.assert:' '    that: [true]' '    fail_msg: "на 3.14 uv sync падає; uv sync: пройшов"' \
  >"$tmproot/u9/infra/ansible/roles/a8/tasks/prose.yml"
assert_exit "11: uv sync у назві, коментарі й тексті повідомлення → 0" 0 "$tmproot/u9"

# Обгортка з `` `# … uv sync …` `` посеред команди — коментар.
make_uv_tree "$tmproot/u10"
printf '%s\n' '#!/usr/bin/env bash' 'exec docker run --rm \' '  `# uv sync на 3.14 падає` \' '  hart-agent:test "$@"' \
  >"$tmproot/u10/infra/ansible/roles/a8/templates/a8-run-agent.sh.j2"
assert_exit "11: uv sync у backtick-коментарі обгортки → 0" 0 "$tmproot/u10"

# autorun.sh — той самий крок для локального автономного прогону.
make_uv_tree "$tmproot/u11"
mkdir -p "$tmproot/u11/tools/scripts"
printf '%s\n' '#!/usr/bin/env bash' '(cd "$WT_DIR/workers/cad" && uv sync)' >"$tmproot/u11/tools/scripts/autorun.sh"
assert_exit "11: голий uv sync в autorun.sh → 1" 1 "$tmproot/u11" "autorun.sh"

# Знахідки рецензії PR #148 (agy, Gemini 3.8 Flash).
make_uv_tree "$tmproot/u12" "$(deps_with 'uv sync --extra dev --no-dev')"
assert_exit "11: --extra dev разом із --no-dev → 1" 1 "$tmproot/u12" "звужує набір прапорцем '--no-dev'"

make_uv_tree "$tmproot/u13" "$(deps_with 'uv sync -q # --extra dev')"
assert_exit "11: --extra dev лише в коментарі в кінці рядка → 1" 1 "$tmproot/u13" "uv sync без '--extra dev'"

make_uv_tree "$tmproot/u14" '' 'jobs:
  python:
    steps:
      - run: uv sync --extra dev --group integration'
assert_exit "11: у CI --group integration, в агента немає → 1" 1 "$tmproot/u14" "uv sync без '--group integration'"

# Еталон у CI через продовження `\`: вимога не губиться.
CI_CONT='jobs:
  python:
    steps:
      - run: uv sync \
          --extra dev'
make_uv_tree "$tmproot/u15" "$(deps_with 'uv sync')" "$CI_CONT"
assert_exit "11: CI з \\, голий uv sync агента → 1" 1 "$tmproot/u15" "uv sync без '--extra dev'"
make_uv_tree "$tmproot/u16" '' "$CI_CONT"
assert_exit "11: CI з \\, агент з --extra dev → 0" 0 "$tmproot/u16"

# handlers/ — теж файли ролі.
make_uv_tree "$tmproot/u17"
mkdir -p "$tmproot/u17/infra/ansible/roles/a8/handlers"
printf '%s\n' '---' '- name: deps' '  ansible.builtin.command: bash -c "cd w && uv sync"' \
  >"$tmproot/u17/infra/ansible/roles/a8/handlers/main.yml"
assert_exit "11: голий uv sync у handlers/ → 1" 1 "$tmproot/u17" "handlers/main.yml"

make_uv_tree "$tmproot/u18" "$(deps_with 'uv sync --extra "dev"')"
assert_exit "11: --extra \"dev\" у лапках → 0" 0 "$tmproot/u18"

make_uv_tree "$tmproot/u19" '' 'jobs:
  python:
    steps:
      - run: |
          cd workers/cad
          uv sync --extra dev'
assert_exit "11: CI — блок run: | → 0" 0 "$tmproot/u19"

make_uv_tree "$tmproot/u20" '' 'jobs:
  python:
    steps:
      - run: uv --directory workers/cad sync --extra dev'
assert_exit "11: CI — uv --directory X sync → 0" 0 "$tmproot/u20"

make_uv_tree "$tmproot/u21" "$(deps_with 'uv sync --extra dev && echo "uv sync ok"')"
assert_exit "11: друга згадка uv sync у рядку — проза → 0" 0 "$tmproot/u21"

make_uv_tree "$tmproot/u22" "$(deps_with 'uv sync --extra dev && uv sync')"
assert_exit "11: друга команда в рядку — голий uv sync → 1" 1 "$tmproot/u22" "uv sync без '--extra dev'"

# Контрприклади окремої сесії Claude (PR #148, ліміт Opus в agy вичерпано).
# Продовження `\` у шаблоні ролі склеюється, як у CI.
make_uv_tree "$tmproot/u23"
printf '%s\n' '#!/usr/bin/env bash' "\"\$RUNNER\" \"\$wt\" bash -c 'cd workers/cad && uv sync \\" \
  "  --quiet' >>\"\$log\" 2>&1" >"$tmproot/u23/infra/ansible/roles/a8/templates/tick.sh.j2"
assert_exit "11: uv sync \\ + --quiet на наступному рядку → 1" 1 "$tmproot/u23" "tick.sh.j2"

make_uv_tree "$tmproot/u24"
printf '%s\n' '#!/usr/bin/env bash' "\"\$RUNNER\" \"\$wt\" bash -c 'cd workers/cad && uv sync \\" \
  "  --extra dev' >>\"\$log\" 2>&1" >"$tmproot/u24/infra/ansible/roles/a8/templates/tick.sh.j2"
assert_exit "11: uv sync \\ + --extra dev на наступному рядку → 0" 0 "$tmproot/u24"

# Еталон — лише job python: extra іншої job агентові не потрібне.
make_uv_tree "$tmproot/u25" '' 'jobs:
  python:
    steps:
      - run: uv sync --extra dev
  docs:
    steps:
      - run: uv sync --extra docs'
assert_exit "11: інша job ставить --extra docs → 0" 0 "$tmproot/u25"

make_uv_tree "$tmproot/u26" '' 'jobs:
  pyworker:
    steps:
      - run: uv sync --extra dev'
assert_exit "11: job python перейменовано → 1" 1 "$tmproot/u26" "у job 'python'"

# Коментарі в кінці рядка: Jinja і YAML — не команди.
make_uv_tree "$tmproot/u27"
printf '%s\n' '#!/usr/bin/env bash' '{# old: uv sync --no-dev #}' 'true' \
  >"$tmproot/u27/infra/ansible/roles/a8/templates/note.sh.j2"
assert_exit "11: uv sync --no-dev у Jinja-коментарі → 0" 0 "$tmproot/u27"

make_uv_tree "$tmproot/u28"
printf '%s\n' '---' '- name: x' '  ansible.builtin.debug:' '    msg: ok  # old approach: uv sync --quiet' \
  >"$tmproot/u28/infra/ansible/roles/a8/tasks/note.yml"
assert_exit "11: uv sync --quiet у YAML-коментарі в кінці рядка → 0" 0 "$tmproot/u28"

# ` #` у лапках — не коментар: голий uv sync за ним видно.
make_uv_tree "$tmproot/u29"
printf '%s\n' '#!/usr/bin/env bash' 'echo " #"; uv sync' >"$tmproot/u29/infra/ansible/roles/a8/templates/q.sh.j2"
assert_exit "11: голий uv sync після \" #\" у лапках → 1" 1 "$tmproot/u29" "q.sh.j2"

# Назва extra — слово, не регекс: `.` не збігається з будь-яким символом.
make_uv_tree "$tmproot/u30" "$(deps_with 'uv sync --extra devXtest')" 'jobs:
  python:
    steps:
      - run: uv sync --extra dev.test'
assert_exit "11: у CI --extra dev.test, в агента devXtest → 1" 1 "$tmproot/u30" "uv sync без '--extra dev.test'"

# ─── Інваріанти 12–13: docker без IPv6, живий вимір фільтра V20 ──────────────
DTPL="infra/ansible/roles/a8/templates/daemon.json.j2"
g_daemon() { make_tree "$1" "$PLAY_OK" "$TASKS_OK"; printf '%s\n' "$2" >"$1/$DTPL"; }
g_daemon "$tmproot/g1" '{ "live-restore": true, "ipv6": true }'
assert_exit "12: daemon.json з \"ipv6\": true → 1" 1 "$tmproot/g1" "daemon.json вмикає IPv6"
g_daemon "$tmproot/g2" '{
  "ipv6": false,
  "live-restore": true
}'
assert_exit "12: \"ipv6\": false → 0" 0 "$tmproot/g2"
g_daemon "$tmproot/g3" '{ "fixed-cidr-v6": "fd00::/80" }'
assert_exit "12: fixed-cidr-v6 → 1" 1 "$tmproot/g3" "daemon.json вмикає IPv6"
g_daemon "$tmproot/g4" '{
  "ipv6": {{ a8_docker_ipv6 | to_json }},
  "live-restore": true
}'
assert_exit "12: \"ipv6\" з Jinja — не буквальне false → 1" 1 "$tmproot/g4" "daemon.json вмикає IPv6"

DEF="infra/ansible/roles/a8/defaults/main.yml"
VER="infra/ansible/roles/a8/tasks/verify.yml"
make_tree "$tmproot/h1" "$PLAY_OK" "$TASKS_OK"
printf '%s\n' '  - deb.debian.org # раптом дописали' >>"$tmproot/h1/$DEF"
assert_exit "13: ціль проби в allowlist → 1" 1 "$tmproot/h1" "є в a8_egress_domains"
make_tree "$tmproot/h2" "$PLAY_OK" "$TASKS_OK"
sed -i '/^a8_egress_probe_host:/d' "$tmproot/h2/$DEF"
assert_exit "13: немає a8_egress_probe_host → 1" 1 "$tmproot/h2" "немає a8_egress_probe_host"
make_tree "$tmproot/h3" "$PLAY_OK" "$TASKS_OK"
sed -i 's/getent ahostsv4 {{ a8_egress_probe_host }}/getent hosts {{ a8_egress_probe_host }}/' "$tmproot/h3/$VER"
assert_exit "13: V20a — getent hosts замість ahostsv4 → 1" 1 "$tmproot/h3" "getent ahostsv4"
make_tree "$tmproot/h4" "$PLAY_OK" "$TASKS_OK"
sed -i 's/ *echo @@NO_GLOBAL_IPV6@@//' "$tmproot/h4/$VER"
assert_exit "13: V20a без маркера @@NO_GLOBAL_IPV6@@ → 1" 1 "$tmproot/h4" "@@NO_GLOBAL_IPV6@@"
make_tree "$tmproot/h5" "$PLAY_OK" "$TASKS_OK"
sed -i '/^      - --network$/d; /^      - host$/d' "$tmproot/h5/$VER"
assert_exit "13: V20b без --network host → 1" 1 "$tmproot/h5" "контроль без --network host"
make_tree "$tmproot/h6" "$PLAY_OK" "$TASKS_OK"
printf '%s\n' '---' '- name: V1 — something' '  ansible.builtin.debug:' '    msg: ok' >"$tmproot/h6/$VER"
assert_exit "13: у verify.yml немає V20 → 1" 1 "$tmproot/h6" "немає V20a–V20e"
make_tree "$tmproot/h7" "$PLAY_OK" "$TASKS_OK"
sed -i 's|/usr/local/bin/a8-run-agent|docker|; s|      - /home/agent/hart|      - run|' "$tmproot/h7/$VER"
assert_exit "13: V20a не через a8-run-agent → 1" 1 "$tmproot/h7" "не йде через a8-run-agent"
make_tree "$tmproot/h8" "$PLAY_OK" "$TASKS_OK"
python3 - "$tmproot/h8/$VER" <<'PY2'
import sys
p = sys.argv[1]; s = open(p).read()
s = s.replace("      - --network\n      - host\n", "      - --network=host\n", 1)
open(p, "w").write(s)
PY2
assert_exit "13: V20b з --network=host одним словом → 0" 0 "$tmproot/h8"

# Знахідки рецензії PR #150 (agy, Gemini 3.8 Flash).
g_daemon "$tmproot/g5" '{
  "ipv6"
    : true,
  "live-restore": true
}'
assert_exit "12: \"ipv6\" і true на різних рядках → 1" 1 "$tmproot/g5" "daemon.json вмикає IPv6"
g_daemon "$tmproot/g6" '{ "default-address-pools": [{ "base": "fd00:a8::/48", "size": 64 }] }'
assert_exit "12: IPv6-пул у default-address-pools → 1" 1 "$tmproot/g6" "IPv6-діапазон у пулі адрес"
g_daemon "$tmproot/g7" '{
  {# IPv6 вимкнено: фільтр лише IPv4 #}
  "ipv6": false,
  "live-restore": true
}'
assert_exit "12: \"ipv6\": false з Jinja-коментарем поруч → 0" 0 "$tmproot/g7"
make_tree "$tmproot/g8" "$PLAY_OK" "$TASKS_OK"
printf '%s\n' '[Service]' 'ExecStart=' 'ExecStart=/usr/bin/dockerd --ipv6 --fixed-cidr-v6 fd00::/80' \
  >"$tmproot/g8/infra/ansible/roles/a8/templates/dockerd-ipv6.conf.j2"
assert_exit "12: --ipv6 у drop-in шаблоні → 1" 1 "$tmproot/g8" "прапорець IPv6"
make_tree "$tmproot/g9" "$PLAY_OK" "$TASKS_OK"
sed -i 's/src: daemon.json.j2/src: daemon-v6.json.j2/' "$tmproot/g9/infra/ansible/roles/a8/tasks/docker.yml"
assert_exit "12: daemon.json ставить інший шаблон → 1" 1 "$tmproot/g9" "ставить не шаблон daemon.json.j2"
make_tree "$tmproot/g10" "$PLAY_OK" "$TASKS_OK"
rm "$tmproot/g10/infra/ansible/roles/a8/tasks/docker.yml"
assert_exit "12: немає задачі, що ставить daemon.json → 1" 1 "$tmproot/g10" "немає 'dest: /etc/docker/daemon.json'"

make_tree "$tmproot/h9" "$PLAY_OK" "$TASKS_OK"
mkdir -p "$tmproot/h9/infra/ansible/group_vars"
printf '%s\n' 'a8_egress_domains:' '  - github.com' '  - deb.debian.org' >"$tmproot/h9/infra/ansible/group_vars/a8.yml"
assert_exit "13: ціль проби в allowlist через group_vars → 1" 1 "$tmproot/h9" "є в a8_egress_domains"
make_tree "$tmproot/h10" "$PLAY_OK" "$TASKS_OK"
printf '%s\n' '  - "deb.debian.org" # у лапках' >>"$tmproot/h10/$DEF"
assert_exit "13: ціль проби в allowlist у лапках → 1" 1 "$tmproot/h10" "є в a8_egress_domains"
make_tree "$tmproot/h11" "$PLAY_OK" "$TASKS_OK"
sed -i 's/      - \*a8_egress_probe/      - echo @@DNS4_OK@@ @@EGRESS_REACHED@@/' "$tmproot/h11/$VER"
assert_exit "13: контроль V20b з фальшивим echo замість зонда → 1" 1 "$tmproot/h11" "бере не той самий зонд"
make_tree "$tmproot/h12" "$PLAY_OK" "$TASKS_OK"
sed -i 's/^- name: \(V20[a-e]\) \(.*\)$/- name: "\1 \2"/' "$tmproot/h12/$VER"
assert_exit "13: назви V20 у лапках → 0" 0 "$tmproot/h12"
make_tree "$tmproot/h13" "$PLAY_OK" "$TASKS_OK"
python3 - "$tmproot/h13/$VER" <<'PY2'
import sys
p = sys.argv[1]; s = open(p).read()
s = s[:s.index("\n- name: V20c")] + "\n"
open(p, "w").write(s)
PY2
assert_exit "13: немає V20c (ipset test) → 1" 1 "$tmproot/h13" "немає V20a–V20e"

# Контрприклади окремої сесії Claude (PR #150, claude-sonnet-5-5).
# K1: контроль іде на адресу агента.
make_tree "$tmproot/k1" "$PLAY_OK" "$TASKS_OK"
sed -i '/a8_egress_probe_host: "{{ a8_v_egress_probe_ip }}"/d; /^  vars:$/d' "$tmproot/k1/$VER"
assert_exit "13: V20b іде на власну адресу, не агента → 1" 1 "$tmproot/k1" "іде не на адресу, яку пробував агент"
# K2: позитивний контроль шляху через docker0.
make_tree "$tmproot/k2" "$PLAY_OK" "$TASKS_OK"
sed -i '/^a8_egress_allowed_probe_host:/d' "$tmproot/k2/$DEF"
assert_exit "13: немає a8_egress_allowed_probe_host → 1" 1 "$tmproot/k2" "позитивного контролю"
make_tree "$tmproot/k3" "$PLAY_OK" "$TASKS_OK"
sed -i 's/^a8_egress_allowed_probe_host: github.com$/a8_egress_allowed_probe_host: example.org/' "$tmproot/k3/$DEF"
assert_exit "13: дозволена ціль поза allowlist → 1" 1 "$tmproot/k3" "немає в a8_egress_domains"
make_tree "$tmproot/k4" "$PLAY_OK" "$TASKS_OK"
sed -i 's/ && echo @@ALLOWED_REACHED@@//' "$tmproot/k4/$VER"
assert_exit "13: V20a без маркера @@ALLOWED_REACHED@@ → 1" 1 "$tmproot/k4" "@@ALLOWED_REACHED@@"
# K3: самі перевірки під охороною.
make_tree "$tmproot/k5" "$PLAY_OK" "$TASKS_OK"
sed -i "/'@@EGRESS_REACHED@@' not in a8_v_egress_agent.stdout/d" "$tmproot/k5/$VER"
assert_exit "13: V20e без умови «REACHED not in» → 1" 1 "$tmproot/k5" "агент поза фільтром пройшов би"
make_tree "$tmproot/k6" "$PLAY_OK" "$TASKS_OK"
sed -i '/a8_v_egress_inset.rc != 0/d' "$tmproot/k6/$VER"
assert_exit "13: V20d без умови про набір → 1" 1 "$tmproot/k6" "вимір можна визнати дійсним без контролю"
make_tree "$tmproot/k7" "$PLAY_OK" "$TASKS_OK"
python3 - "$tmproot/k7/$VER" <<'PY2'
import sys
p = sys.argv[1]; s = open(p).read()
i = s.index("- name: V20e")
s = s[:i] + s[i:].replace("  when: (a8_egress_enabled | bool) and (a8_egress_enforce | bool)", "  when: false", 1)
open(p, "w").write(s)
PY2
assert_exit "13: V20e вимкнено when: false → 1" 1 "$tmproot/k7" "її можна тихо вимкнути"
make_tree "$tmproot/k8" "$PLAY_OK" "$TASKS_OK"
python3 - "$tmproot/k8/$VER" <<'PY2'
import sys
p = sys.argv[1]; s = open(p).read()
s = s.replace("      - --network\n      - host\n", "      # --network host тут був\n      - --network\n      - bridge\n", 1)
open(p, "w").write(s)
PY2
assert_exit "13: --network host лише в коментарі V20b → 1" 1 "$tmproot/k8" "контроль без --network host"
# K4: інваріант 12 — задачі, коментарі, лапки.
make_tree "$tmproot/k9" "$PLAY_OK" "$TASKS_OK"
printf '%s\n' '' '- name: Enable IPv6 later' '  ansible.builtin.copy:' "    content: '{\"live-restore\": true}'" \
  '    dest: /etc/docker/daemon.json' >>"$tmproot/k9/infra/ansible/roles/a8/tasks/docker.yml"
assert_exit "12: друга задача пише daemon.json через content → 1" 1 "$tmproot/k9" "ставить не шаблон daemon.json.j2"
make_tree "$tmproot/k10" "$PLAY_OK" "$TASKS_OK"
printf '%s\n' '' '- name: Patch daemon.json' '  ansible.builtin.command: jq ".ipv6=true" /etc/docker/daemon.json' \
  >>"$tmproot/k10/infra/ansible/roles/a8/tasks/docker.yml"
assert_exit "12: jq '.ipv6=true' у задачі → 1" 1 "$tmproot/k10" "задача ролі вмикає IPv6"
g_daemon "$tmproot/k11" '{
  {# не вмикати "ipv6": true, див. #150 #}
  "live-restore": true
}'
assert_exit "12: \"ipv6\": true лише в Jinja-коментарі з # усередині → 0" 0 "$tmproot/k11"
make_tree "$tmproot/k12" "$PLAY_OK" "$TASKS_OK"
sed -i 's|    src: daemon.json.j2|    src: "daemon.json.j2"|; s|    dest: /etc/docker/daemon.json|    dest: "/etc/docker/daemon.json"|' "$tmproot/k12/infra/ansible/roles/a8/tasks/docker.yml"
assert_exit "12: src і dest у лапках → 0" 0 "$tmproot/k12"
# K5: allowlist у рядок і ціль через Jinja.
make_tree "$tmproot/k13" "$PLAY_OK" "$TASKS_OK"
mkdir -p "$tmproot/k13/infra/ansible/group_vars"
printf '%s\n' 'a8_egress_domains: [github.com, deb.debian.org]' >"$tmproot/k13/infra/ansible/group_vars/a8.yml"
assert_exit "13: ціль у списку доменів у рядок [..] → 1" 1 "$tmproot/k13" "є в a8_egress_domains"
make_tree "$tmproot/k14" "$PLAY_OK" "$TASKS_OK"
sed -i 's/^a8_egress_probe_host: deb.debian.org$/a8_egress_probe_host: "{{ a8_egress_domains | last }}"/' "$tmproot/k14/$DEF"
assert_exit "13: ціль проби через Jinja → 1" 1 "$tmproot/k14" "не буквальне ім'я хоста"

# ─── Інваріант 14: prune docker не видаляє образ агента ─────────────────────
# Реальна вада 2026-10-11 (issue #117): ручний prune без фільтра мітки видалив
# образ агента — три failed поспіль, пауза черги.
SVC_HEAD='[Service]
Type=oneshot'
make_prune_tree "$tmproot/p1" "$SVC_HEAD
ExecStart=/usr/bin/docker system prune -af --filter \"until=168h\""
assert_exit "інв.14: prune без фільтра мітки → 1" 1 "$tmproot/p1" "prune без --filter"

make_prune_tree "$tmproot/p2" "$SVC_HEAD
ExecStart=/usr/bin/docker system prune -af --filter 'until=168h' --filter 'label!=hart.keep=true'"
assert_exit "інв.14: фільтр в одинарних лапках → 0" 0 "$tmproot/p2"

make_prune_tree "$tmproot/p3" "$SVC_HEAD
ExecStart=/usr/bin/docker system prune -af --filter=label!=hart.keep=true"
assert_exit "інв.14: форма --filter=label!=… → 0" 0 "$tmproot/p3"

# Фільтр лише в коментарі — до docker не доходить.
make_prune_tree "$tmproot/p4" "$SVC_HEAD
# --filter \"label!=hart.keep=true\"
ExecStart=/usr/bin/docker system prune -af"
assert_exit "інв.14: фільтр лише в коментарі → 1" 1 "$tmproot/p4" "prune без --filter"

# Фільтр у ХВОСТОВОМУ коментарі — теж не доходить до docker (рецензія Flash, PR #232).
make_prune_tree "$tmproot/p4b" "$SVC_HEAD
ExecStart=/usr/bin/docker system prune -af # --filter \"label!=hart.keep=true\""
assert_exit "інв.14: фільтр у хвостовому коментарі → 1" 1 "$tmproot/p4b" "prune без --filter"

# ` #` усередині лапок — не коментар: фільтр після нього діє.
make_prune_tree "$tmproot/p4c" "$SVC_HEAD
ExecStart=/bin/sh -c \"echo ' #'; /usr/bin/docker system prune -af --filter label!=hart.keep=true\""
assert_exit "інв.14: ' #' у лапках не зрізає фільтр → 0" 0 "$tmproot/p4c"

# Два prune в одному рядку: фільтр першого не рятує від другого (контрприклад 1.1).
make_prune_tree "$tmproot/p4d" "$SVC_HEAD
ExecStart=/bin/sh -c \"docker system prune -af --filter label!=hart.keep=true && docker image prune -af\""
assert_exit "інв.14: другий prune у рядку без фільтра → 1" 1 "$tmproot/p4d" "prune без --filter"

make_prune_tree "$tmproot/p4e" "$SVC_HEAD
ExecStart=/bin/sh -c \"docker system prune -af --filter label!=hart.keep=true; docker image prune -f --filter label!=hart.keep=true\""
assert_exit "інв.14: два prune у рядку, обидва з фільтром → 0" 0 "$tmproot/p4e"

# Фільтр після межі команди належить іншій команді.
make_prune_tree "$tmproot/p4f" "$SVC_HEAD
ExecStart=/bin/sh -c \"docker image prune -af; echo --filter label!=hart.keep=true\""
assert_exit "інв.14: фільтр після ; — у чужій команді → 1" 1 "$tmproot/p4f" "prune без --filter"

# Продовження рядка: фільтр на наступному рядку — та сама команда.
make_prune_tree "$tmproot/p5" "$SVC_HEAD
ExecStart=/usr/bin/docker system prune -af \\
  --filter \"label!=hart.keep=true\""
assert_exit "інв.14: фільтр після продовження \\ → 0" 0 "$tmproot/p5"

# Інша мітка чи інше значення — не наша.
make_prune_tree "$tmproot/p6" "$SVC_HEAD
ExecStart=/usr/bin/docker system prune -af --filter \"label!=hart.keep=false\""
assert_exit "інв.14: label!=hart.keep=false → 1" 1 "$tmproot/p6" "prune без --filter"

# Друга команда без фільтра деінде в ролі — теж видалить образ.
make_prune_tree "$tmproot/p7"
printf '%s\n' '---' '- name: extra prune' '  ansible.builtin.command: docker image prune -af' \
  >"$tmproot/p7/infra/ansible/roles/a8/tasks/extra.yml"
assert_exit "інв.14: друга команда docker image prune без фільтра → 1" 1 "$tmproot/p7" "prune без --filter"

# Команди prune немає зовсім — не «все гаразд», а «не перевірено».
make_prune_tree "$tmproot/p8" "$SVC_HEAD
ExecStart=/bin/true"
assert_exit "інв.14: жодної команди prune → 1" 1 "$tmproot/p8" "немає жодної команди docker system/image prune"

# Юніти є, але жодна задача їх не ставить — живуть лише на машині.
make_prune_tree "$tmproot/p9" "" "" '---
# - docker-prune.service
# - docker-prune.timer
- name: nothing
  ansible.builtin.debug:
    msg: hi'
assert_exit "інв.14: юніти prune згадано лише в коментарі задач → 1" 1 "$tmproot/p9"
grep -qF "жодна задача ролі не ставить docker-prune.service" "$tmproot/out" &&
  grep -qF "жодна задача ролі не ставить docker-prune.timer" "$tmproot/out" ||
  { echo "✗ інв.14: очікував порушення для обох юнітів"; sed 's/^/    /' "$tmproot/out"; fail=1; }

# Юніт названо лише в задачі ПЕРЕВІРКИ (як V21 у verify.yml) — вона його не
# ставить. Саме так перша редакція інваріанта пропускала мутацію 37.
make_prune_tree "$tmproot/p9b" "" "" '---
- name: V21a — inspect prune unit
  ansible.builtin.shell: |
    systemctl cat docker-prune.service
    systemctl is-enabled docker-prune.timer
  changed_when: false'
assert_exit "інв.14: юніти prune лише в задачі перевірки (systemctl cat) → 1" 1 "$tmproot/p9b"
grep -qF "жодна задача ролі не ставить docker-prune.service" "$tmproot/out" ||
  { echo "✗ інв.14: перевірка без встановлення зарахована як встановлення"; sed 's/^/    /' "$tmproot/out"; fail=1; }

make_prune_tree "$tmproot/p10"
rm "$tmproot/p10/infra/ansible/roles/a8/templates/docker-prune.timer.j2"
assert_exit "інв.14: шаблону таймера немає → 1" 1 "$tmproot/p10" "немає шаблону"

DF_HEAD='FROM node:22
RUN apt-get update \
 && apt-get install -y --no-install-recommends libgl1 \
 && rm -rf /var/lib/apt/lists/*'
make_prune_tree "$tmproot/p11" "" "$DF_HEAD"
assert_exit "інв.14: Dockerfile без LABEL → 1" 1 "$tmproot/p11" "немає LABEL hart.keep=true"

make_prune_tree "$tmproot/p12" "" "$DF_HEAD
LABEL org.example=1 hart.keep=\"true\""
assert_exit "інв.14: LABEL з лапками серед інших міток → 0" 0 "$tmproot/p12"

make_prune_tree "$tmproot/p13" "" "$DF_HEAD
# LABEL hart.keep=true"
assert_exit "інв.14: LABEL лише в коментарі → 1" 1 "$tmproot/p13" "немає LABEL hart.keep=true"

make_prune_tree "$tmproot/p13b" "" "$DF_HEAD
LABEL org.example=1 # hart.keep=true"
assert_exit "інв.14: LABEL hart.keep лише в хвостовому коментарі → 1" 1 "$tmproot/p13b" "немає LABEL hart.keep=true"

# Юніт prune згадано лише в хвостовому коментарі задачі template — не ставиться.
make_prune_tree "$tmproot/p13c" "" "" '---
- name: Install units
  ansible.builtin.template:
    src: "{{ item }}.j2"
    dest: "/etc/systemd/system/{{ item }}"
  loop:
    - a8-tick.service # docker-prune.service docker-prune.timer'
assert_exit "інв.14: юніти prune лише в хвостовому коментарі задачі → 1" 1 "$tmproot/p13c"
grep -qF "жодна задача ролі не ставить docker-prune.timer" "$tmproot/out" ||
  { echo "✗ інв.14: хвостовий коментар задачі зараховано як встановлення"; sed 's/^/    /' "$tmproot/out"; fail=1; }

# Діє останнє значення ключа (контрприклад 4.2).
make_prune_tree "$tmproot/p13d" "" "$DF_HEAD
LABEL hart.keep=true
LABEL hart.keep=false"
assert_exit "інв.14: hart.keep=true, а нижче hart.keep=false → 1" 1 "$tmproot/p13d" "немає LABEL hart.keep=true"

make_prune_tree "$tmproot/p13e" "" "$DF_HEAD
LABEL hart.keep=false
LABEL a=1 hart.keep=true"
assert_exit "інв.14: false, а нижче true → 0" 0 "$tmproot/p13e"

# Мітка в проміжній стадії до фінального образу не доходить.
make_prune_tree "$tmproot/p14" "" "FROM ghcr.io/astral-sh/uv:0.12.17 AS uv
LABEL hart.keep=true
$DF_HEAD"
assert_exit "інв.14: LABEL лише в проміжній стадії → 1" 1 "$tmproot/p14" "немає LABEL hart.keep=true"

make_prune_tree "$tmproot/p15" "" "$DF_HEAD
LABEL hart.keep=truer"
assert_exit "інв.14: hart.keep=truer — не та мітка → 1" 1 "$tmproot/p15" "немає LABEL hart.keep=true"

# ─── Інваріант 15: ключ у authorized_keys — лише з restrict і command= ───────
akey_tree() { # akey_tree <тека> <вміст tasks/akey.yml>
  make_tree "$1" "$PLAY_OK" "$TASKS_OK"
  # lineinfile — від agent, copy — від root (інакше фікстуру ловить ще й інваріант 22:
  # запис у теку agent від root, а copy від непривілейованого користувача на A8 падає);
  # тут перевіряється лише інваріант 15.
  if [[ "$2" == *lineinfile* || "$2" == *slurp* || "$2" == *authorized_key* ]]; then
    printf '%s\n  become: true\n  become_user: "{{ a8_agent_user }}"\n' "$2" >"$1/infra/ansible/roles/a8/tasks/akey.yml"
  else
    printf '%s\n' "$2" >"$1/infra/ansible/roles/a8/tasks/akey.yml"
  fi
}
akey_tree "$tmproot/k1" '---
- name: Authorize key
  ansible.builtin.lineinfile:
    path: /home/agent/.ssh/authorized_keys
    line: restrict,command="/usr/local/bin/a8-ctl" {{ k }}'
assert_exit "інв.15: lineinfile з restrict і command= → 0" 0 "$tmproot/k1"

akey_tree "$tmproot/k2" '---
- name: Authorize key
  ansible.builtin.lineinfile:
    path: /home/agent/.ssh/authorized_keys
    line: command="/usr/local/bin/a8-ctl" {{ k }}'
assert_exit "інв.15: без restrict → 1" 1 "$tmproot/k2" "без restrict"

akey_tree "$tmproot/k3" '---
- name: Authorize key
  ansible.builtin.copy:
    content: "restrict {{ k }}"
    dest: /home/agent/.ssh/authorized_keys'
# copy у теку agent — ще й порушення 22 (файл пише сам agent), тож тут два порушення.
assert_exit "інв.15: copy без command= → 1" 1 "$tmproot/k3"
grep -qF "без command=" "$tmproot/out" || { echo "✗ інв.15: copy без command= — немає «без command=»"; fail=1; }

akey_tree "$tmproot/k4" '---
- name: Authorize key
  # restrict,command="/usr/local/bin/a8-ctl" — лише в коментарі
  ansible.builtin.lineinfile:
    path: /home/agent/.ssh/authorized_keys
    line: "{{ k }}"'
assert_exit "інв.15: restrict і command= лише в коментарі → 1" 1 "$tmproot/k4"
grep -qF "без restrict" "$tmproot/out" && grep -qF "без command=" "$tmproot/out" ||
  { echo "✗ інв.15: очікував обидва порушення для k4"; sed 's/^/    /' "$tmproot/out"; fail=1; }

akey_tree "$tmproot/k5" '---
- name: Read keys
  ansible.builtin.slurp:
    src: /home/agent/.ssh/authorized_keys'
assert_exit "інв.15: лише читання (slurp) → 0" 0 "$tmproot/k5"

akey_tree "$tmproot/k6" '---
- name: Authorize key
  ansible.posix.authorized_key:
    user: agent
    key: "{{ k }}"
    key_options: restrict,command="/usr/local/bin/a8-ctl"'
assert_exit "інв.15: модуль authorized_key з key_options restrict,command= → 0" 0 "$tmproot/k6"

# ─── Інваріант 17: ключ a8-ctl у змінних — у форматі a8_ctl_pubkey_re (#301) ──
# Вираз береться з чинних defaults ролі: тест перевіряє розбір, а не копію виразу.
KEY_RE_LINES="$(sed -n '/^a8_ctl_pubkey_formats:/,/^a8_ctl_pubkey_re:/p' "$REPO/infra/ansible/roles/a8/defaults/main.yml")"
GOOD_KEY="ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILlNFDkKQRcRq2c1i1TaZWUtvoCpy8sbgQEOOzluehSS a8-ctl@t470"
ctlkey_tree() { # ctlkey_tree <тека> <рядок a8_ctl_pubkey у group_vars> [<assert у tasks>]
  make_tree "$1" "$PLAY_OK" "$TASKS_OK
- name: Check key
  ansible.builtin.assert:
    that:
      - ${3:-item is match(a8_ctl_pubkey_re)}
  loop: \"{{ a8_ctl_pubkeys }}\""
  printf '%s\n' 'a8_ctl_pubkey: ""' "$KEY_RE_LINES" >>"$1/infra/ansible/roles/a8/defaults/main.yml"
  mkdir -p "$1/infra/ansible/group_vars"
  printf '%s\n' "$2" >"$1/infra/ansible/group_vars/a8.yml"
}
ctlkey_tree "$tmproot/c1" "a8_ctl_pubkey: \"$GOOD_KEY\""
assert_exit "інв.17: повний ed25519 з коментарем → 0" 0 "$tmproot/c1"
ctlkey_tree "$tmproot/c2" 'a8_ctl_pubkey: "ssh-ed25519 A== a8-ctl@t470"'
assert_exit "інв.17: короткий base64 A== → 1" 1 "$tmproot/c2" "не проходить a8_ctl_pubkey_re"
ctlkey_tree "$tmproot/c3" "a8_ctl_pubkey: \"no-pty,permitopen=*:* $GOOD_KEY\""
assert_exit "інв.17: власні опції перед ключем → 1" 1 "$tmproot/c3" "не проходить a8_ctl_pubkey_re"
ctlkey_tree "$tmproot/c4" "a8_ctl_pubkey: $GOOD_KEY"
assert_exit "інв.17: без лапок — розбір не читає, fail closed → 1" 1 "$tmproot/c4" "не в подвійних лапках одним рядком"
ctlkey_tree "$tmproot/c5" "a8_ctl_local_pubkey: \"ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAILlNFDkKQRcRq2c1i1TaZWUtvoCpy8sbgQEOOzlueh a8-ctl@a8\""
assert_exit "інв.17: друга змінна ключа (S3) теж звіряється, base64 на 2 коротший → 1" 1 "$tmproot/c5" "не проходить a8_ctl_pubkey_re"
ctlkey_tree "$tmproot/c6" "a8_ctl_pubkey: \"$GOOD_KEY\"" "item is match('^ssh-')"
assert_exit "інв.17: assert ролі не через a8_ctl_pubkey_re → 1" 1 "$tmproot/c6" "assert ключа a8-ctl не через a8_ctl_pubkey_re"
ctlkey_tree "$tmproot/c7" 'a8_ctl_pubkey: ""'
assert_exit "інв.17: порожньо — ключа немає → 0" 0 "$tmproot/c7"
ctlkey_tree "$tmproot/c8" "a8_ctl_pubkey: \"$GOOD_KEY\""
sed -i 's/{{ a8_ctl_pubkey_formats | join(.|.) }}/ssh-ed25519 .*/' "$tmproot/c8/infra/ansible/roles/a8/defaults/main.yml"
assert_exit "інв.17: a8_ctl_pubkey_re без списку форматів — звірити нічим → 1" 1 "$tmproot/c8" "формат ключа a8-ctl нема з чим звірити"

# ─── Мутації чинної ролі ───────────────────────────────────────────────────
# Копія справжньої ролі, у яку по черзі вносимо кожну з трьох реальних вад.
# Спершу доводимо, що НЕзламана копія зелена — інакше наступні три тести
# червоніли б із будь-якої причини, і мутація нічого б не доводила.
mut="$tmproot/mut"
mkdir -p "$mut/infra"
cp -r "$REPO/infra/ansible" "$mut/infra/ansible"
# Еталон системних бібліотек образу агента (інваріант 9).
cp -r "$REPO/infra/docker" "$mut/infra/docker"
# Еталон uv sync (інваріант 11) і локальний автономний прогін.
mkdir -p "$mut/.github/workflows" "$mut/tools/scripts"
cp "$REPO/.github/workflows/ci.yml" "$mut/.github/workflows/ci.yml"
cp "$REPO/tools/scripts/autorun.sh" "$mut/tools/scripts/autorun.sh"
# Спільна обгортка git і скрипти на хості (інваріант 16, #291): check-ansible
# звіряє HGIT_SAFE і «git тільки через hgit» саме в цих копіях.
cp "$REPO/tools/scripts/a8-git-lib.sh" "$mut/tools/scripts/a8-git-lib.sh"
cp "$REPO/tools/scripts/a8-requeue.sh" "$mut/tools/scripts/a8-requeue.sh"
cp "$REPO/tools/scripts/a8-queue.sh" "$mut/tools/scripts/a8-queue.sh"
# Backstop заборонених шляхів (інваріант 18, #302 D): скрипти ролі мусять бути в ньому.
cp "$REPO/tools/scripts/check-forbidden-paths.sh" "$mut/tools/scripts/check-forbidden-paths.sh"
# Залежності тестів приймання (інваріант 9а).
cp -r "$REPO/tools/acceptance" "$mut/tools/acceptance"
assert_exit "мутація 0: чинна роль як є → 0" 0 "$mut"

sed -i 's|^\(\s*\)ansible_shell_executable: /bin/bash|\1# знято мутацією|' "$mut/infra/ansible/a8.yml"
assert_exit "мутація 1: прибрано bash із play → 1" 1 "$mut"
cp -r "$REPO/infra/ansible/a8.yml" "$mut/infra/ansible/a8.yml"

python3 - "$mut/infra/ansible/roles/a8/tasks/main.yml" <<'PY'
import re, sys
p = sys.argv[1]
s = open(p).read()
s = re.sub(
    r'include_tasks:\n\s*file: (\S+)\n\s*apply:\n\s*tags: \[[^\]]*\]',
    r'include_tasks: \1',
    s,
)
open(p, 'w').write(s)
PY
assert_exit "мутація 2: include_tasks назад у рядкову форму → 1" 1 "$mut"
cp "$REPO/infra/ansible/roles/a8/tasks/main.yml" "$mut/infra/ansible/roles/a8/tasks/main.yml"

python3 - "$mut/infra/ansible/roles/a8/tasks/verify.yml" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
s = s.replace(
    "  ansible.builtin.command:\n    argv:\n      - /usr/local/bin/a8-run-agent\n",
    "  ansible.builtin.command: >-\n    /usr/local/bin/a8-run-agent\n",
    1,
)
open(p, 'w').write(s)
PY
assert_exit "мутація 3: зонд назад у рядкову форму → 1" 1 "$mut"
cp "$REPO/infra/ansible/roles/a8/tasks/verify.yml" "$mut/infra/ansible/roles/a8/tasks/verify.yml"

# Мутація 4 — повертаємо в зонд shell-змінну, тобто рівно ту ваду, через яку
# V6b падала 2026-09-19 при справному середовищі.
python3 - "$mut/infra/ansible/roles/a8/tasks/verify.yml" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
# Прив'язка саме до РЯДКА КОДУ, а не до першого входження підрядка:
# `printenv HOME` згадується ще й у коментарі над зондом, і мутація без
# відступу правила б коментар, лишаючи код цілим. Guard тоді законно мовчить,
# а тест «проходить», доводячи лише власну присутність (docs/16 §8.1).
anchor = "\n        printenv HOME\n"
assert anchor in s, "фікстура застаріла: у зонді немає рядка `printenv HOME`"
s = s.replace(anchor, '\n        echo "HOME=$HOME"\n', 1)
open(p, 'w').write(s)
PY
assert_exit "мутація 4: shell-змінна назад у зонд → 1" 1 "$mut"
cp "$REPO/infra/ansible/roles/a8/tasks/verify.yml" "$mut/infra/ansible/roles/a8/tasks/verify.yml"

# Мутація 5 — повертаємо login-shell у зонд V10a. Прив'язка за відступом до
# рядка коду, а не до підрядка: `-c` трапляється в тексті часто.
python3 - "$mut/infra/ansible/roles/a8/tasks/verify.yml" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
anchor = "      - -c\n      - command -v lefthook\n"
assert anchor in s, "фікстура застаріла: V10a більше не виглядає так"
s = s.replace(anchor, "      - -lc\n      - command -v lefthook\n", 1)
open(p, 'w').write(s)
PY
assert_exit "мутація 5: login-shell назад у зонд → 1" 1 "$mut"
cp "$REPO/infra/ansible/roles/a8/tasks/verify.yml" "$mut/infra/ansible/roles/a8/tasks/verify.yml"

# Мутація 6 — повертаємо обгортці дієслово `check`. Це і є та вада, через яку
# оракул останньої дозволеної задачі дня падав би кодом 11. Тестом її не
# дістати: a8-tick.test.sh підміняє обгортку заглушкою.
python3 - "$mut/infra/ansible/roles/a8/templates/a8-run-agent.sh.j2" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
anchor = "\n/usr/local/bin/a8-guard check-run >&2\n"
assert anchor in s, "фікстура застаріла: обгортка більше не кличе guard так"
s = s.replace(anchor, "\n/usr/local/bin/a8-guard check >&2\n", 1)
open(p, 'w').write(s)
PY
assert_exit "мутація 6: обгортка назад на 'a8-guard check' → 1" 1 "$mut"
cp "$REPO/infra/ansible/roles/a8/templates/a8-run-agent.sh.j2" "$mut/infra/ansible/roles/a8/templates/a8-run-agent.sh.j2"

# Мутація 7 — повертаємо verify.yml до судження про машину за змінною play'ю.
# Саме так `--tags verify` без `-e` повідомляв «КРЕДЕНШАЛА НА PUSH НЕМАЄ» при
# налаштованому deploy_key на машині (2026-09-20).
python3 - "$mut/infra/ansible/roles/a8/tasks/verify.yml" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
anchor = "  when: a8_v_push_kind != 'none'\n"
assert anchor in s, "фікстура застаріла: V11 більше не гілкується так"
s = s.replace(anchor, "  when: a8_push_credential_kind != 'none'\n", 1)
open(p, 'w').write(s)
PY
assert_exit "мутація 7: verify.yml назад на змінну play'ю → 1" 1 "$mut"
cp "$REPO/infra/ansible/roles/a8/tasks/verify.yml" "$mut/infra/ansible/roles/a8/tasks/verify.yml"

# Мутація 8 — знімаємо `| bool` з умови примусу egress. Саме на цьому впало
# застосування на A8 2026-09-21, а на старішому ansible-core та сама вада
# мовчки інвертує прапорець замість падіння.
python3 - "$mut/infra/ansible/roles/a8/tasks/main.yml" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
anchor = "  when:\n    - a8_egress_enabled | bool\n    - a8_egress_enforce | bool\n"
assert anchor in s, "фікстура застаріла: умова примусу egress виглядає інакше"
s = s.replace(anchor, "  when:\n    - a8_egress_enabled\n    - a8_egress_enforce\n", 1)
open(p, 'w').write(s)
PY
assert_exit "мутація 8: умова egress без '| bool' → 1" 1 "$mut"
cp "$REPO/infra/ansible/roles/a8/tasks/main.yml" "$mut/infra/ansible/roles/a8/tasks/main.yml"

# Мутація 9 — той самий клас у тернарнику стану таймера. Це найнебезпечніший
# випадок: `-e a8_tick_timer_enabled=false` на ansible-core 2.16 дає "started".
python3 - "$mut/infra/ansible/roles/a8/tasks/main.yml" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
anchor = "'started' if a8_tick_timer_enabled | bool else 'stopped'"
assert anchor in s, "фікстура застаріла: тернарник стану таймера виглядає інакше"
s = s.replace(anchor, "'started' if a8_tick_timer_enabled else 'stopped'", 1)
open(p, 'w').write(s)
PY
assert_exit "мутація 9: тернарник таймера без '| bool' → 1" 1 "$mut"
cp "$REPO/infra/ansible/roles/a8/tasks/main.yml" "$mut/infra/ansible/roles/a8/tasks/main.yml"

# Мутація 10 — той самий клас у ШАБЛОНІ. Перша редакція інваріанта 8 дивилась
# лише в tasks/ і цю міну не бачила: при `-e a8_egress_enforce=false` рядок
# "false" у Jinja істинний, тож відрендерився б код, який ПОВЕРТАЄ правила
# примусу кожні 30 хв, поки роль їх одноразово знімає.
python3 - "$mut/infra/ansible/roles/a8/templates/a8-egress-refresh.sh.j2" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
anchor = "{% if a8_egress_enforce | bool %}"
assert anchor in s, "фікстура застаріла: умова примусу в шаблоні виглядає інакше"
s = s.replace(anchor, "{% if a8_egress_enforce %}", 1)
open(p, 'w').write(s)
PY
assert_exit "мутація 10: Jinja-умова в шаблоні без '| bool' → 1" 1 "$mut"
cp "$REPO/infra/ansible/roles/a8/templates/a8-egress-refresh.sh.j2" "$mut/infra/ansible/roles/a8/templates/a8-egress-refresh.sh.j2"

# Мутації 11–13 — інваріант 9, паритет системних бібліотек з образом воркера.
AGENT_DF="infra/ansible/roles/a8/files/agent.Dockerfile"
CAD_DF="infra/docker/cad-worker.Dockerfile"

# 11: з образу агента зникла одна бібліотека — рівно та, без якої оракул
# воркера на A8 давав rc=2 (libGL.so.1).
python3 - "$mut/$AGENT_DF" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
anchor = "libgl1 libglu1-mesa"
assert anchor in s, "фікстура застаріла: рядок пакетів в agent.Dockerfile виглядає інакше"
s = s.replace(anchor, "libglu1-mesa", 1)
open(p, 'w').write(s)
PY
assert_exit "мутація 11: з образу агента прибрано libgl1 → 1" 1 "$mut"
cp "$REPO/$AGENT_DF" "$mut/$AGENT_DF"

# 12: воркер отримав нову бібліотеку, а агент — ні. Перевірка йде ЗА еталоном,
# а не за списком, переписаним у скрипт.
python3 - "$mut/$CAD_DF" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
anchor = "AS runner\n\nRUN apt-get update && apt-get install -y --no-install-recommends \\\n"
assert anchor in s, "фікстура застаріла: runtime-стадія cad-worker.Dockerfile виглядає інакше"
s = s.replace(anchor, anchor + "    libxkbcommon0 \\\n", 1)
open(p, 'w').write(s)
PY
assert_exit "мутація 12: у воркера нова бібліотека, в агента немає → 1" 1 "$mut"
cp "$REPO/$CAD_DF" "$mut/$CAD_DF"

# 13: runtime-стадію перейменовано — розбір не знаходить жодного пакета.
# Порожній еталон мусить бути червоним: інакше інваріант «проходить», не
# виконавшись (той самий клас, що з grep у інваріанті 8).
sed -i 's/ AS runner$/ AS runtime/' "$mut/$CAD_DF"
assert_exit "мутація 13: еталон не розібрано (стадію перейменовано) → 1" 1 "$mut"
cp "$REPO/$CAD_DF" "$mut/$CAD_DF"

# 14: еталона немає взагалі (перейменовано, видалено). Мовчазний пропуск тут
# був першою редакцією інваріанта — знайшов рецензент (Gemini 3.8 Flash).
rm "$mut/$CAD_DF"
assert_exit "мутація 14: cad-worker.Dockerfile відсутній → 1" 1 "$mut"
cp "$REPO/$CAD_DF" "$mut/$CAD_DF"

# 14а: модуль, який уже вимагають тести приймання, зник з образу агента (#460).
sed -i 's/ python3-yaml / /' "$mut/$AGENT_DF"
assert_exit "мутація 14а: в образі агента немає python3-yaml → 1" 1 "$mut" "вимагає python-модуль yaml"
cp "$REPO/$AGENT_DF" "$mut/$AGENT_DF"

# 14б: новий тест приймання вимагає модуля, якого в образі немає.
printf '%s\n' "python3 -c 'import jinja2, requests' 2>/dev/null || exit 2" >"$mut/tools/acceptance/new.test.sh"
assert_exit "мутація 14б: новий тест із модулем поза образом → 1" 1 "$mut" "вимагає python-модуль requests"
rm "$mut/tools/acceptance/new.test.sh"

# 15: друга інструкція `apt-get install` у runtime-стадії воркера. Парсер,
# що зупинявся на першому `&&`, її не бачив.
python3 - "$mut/$CAD_DF" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
anchor = "    && rm -rf /var/lib/apt/lists/*\n\nRUN useradd"
assert anchor in s, "фікстура застаріла: кінець apt-шару runtime-стадії виглядає інакше"
s = s.replace(anchor, "    && rm -rf /var/lib/apt/lists/*\nRUN apt-get update && apt-get install -y libxkbcommon0 && rm -rf /var/lib/apt/lists/*\n\nRUN useradd", 1)
open(p, 'w').write(s)
PY
assert_exit "мутація 15: друга apt-get install у воркері, в агента пакета немає → 1" 1 "$mut"
cp "$REPO/$CAD_DF" "$mut/$CAD_DF"

# 16: пакет із піном версії (`імʼя=версія`) — теж пакет еталона.
python3 - "$mut/$CAD_DF" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
anchor = "AS runner\n\nRUN apt-get update && apt-get install -y --no-install-recommends \\\n"
assert anchor in s, "фікстура застаріла: runtime-стадія cad-worker.Dockerfile виглядає інакше"
s = s.replace(anchor, anchor + "    libxkbcommon0=1.5.0-1 \\\n", 1)
open(p, 'w').write(s)
PY
assert_exit "мутація 16: у воркера пакет із піном версії, в агента немає → 1" 1 "$mut"
cp "$REPO/$CAD_DF" "$mut/$CAD_DF"

# 17: пакет із суфіксом архітектури (`імʼя:amd64`) — теж пакет еталона.
# Знайшов рецензент (agy, Claude Opus 4.6, PR #142).
python3 - "$mut/$CAD_DF" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
anchor = "AS runner\n\nRUN apt-get update && apt-get install -y --no-install-recommends \\\n"
assert anchor in s, "фікстура застаріла: runtime-стадія cad-worker.Dockerfile виглядає інакше"
s = s.replace(anchor, anchor + "    libxkbcommon0:amd64 \\\n", 1)
open(p, 'w').write(s)
PY
assert_exit "мутація 17: у воркера пакет із :amd64, в агента немає → 1" 1 "$mut"
cp "$REPO/$CAD_DF" "$mut/$CAD_DF"

# Мутації 18–23 — інваріант 10, мережа збірки й мережа агента.
TASKS_MAIN="infra/ansible/roles/a8/tasks/main.yml"
RUNNER="infra/ansible/roles/a8/templates/a8-run-agent.sh.j2"

# 18: збірка знову без мережі хоста — рівно стан, у якому 2026-09-28 впало
# застосування (apt-get → deb.debian.org, connection timed out).
python3 - "$mut/$TASKS_MAIN" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
anchor = "    docker build\n    --network host\n"
assert anchor in s, "фікстура застаріла: задача збірки образу виглядає інакше"
s = s.replace(anchor, "    docker build\n", 1)
open(p, 'w').write(s)
PY
assert_exit "мутація 18: зі збірки прибрано --network host → 1" 1 "$mut" "docker build без --network host"
cp "$REPO/$TASKS_MAIN" "$mut/$TASKS_MAIN"

# 19: агент у мережі хоста — поза DOCKER-USER, тобто без allowlist'а.
python3 - "$mut/$RUNNER" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
anchor = "exec docker run --rm \\\n"
assert anchor in s, "фікстура застаріла: обгортка більше не запускає контейнер так"
s = s.replace(anchor, anchor + "  --network host \\\n", 1)
open(p, 'w').write(s)
PY
assert_exit "мутація 19: обгортка запускає агента з --network host → 1" 1 "$mut" "шаблон чи файл ролі задає мережу контейнера"
cp "$REPO/$RUNNER" "$mut/$RUNNER"

# 20: агент у власній мережі — свій міст br-…, правило на docker0 його не бачить.
python3 - "$mut/$RUNNER" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
anchor = "[[ -n \"${A8_CONTAINER_NAME:-}\" ]] && OPT_ARGS+=(--name \"$A8_CONTAINER_NAME\")\n"
assert anchor in s, "фікстура застаріла: необов'язкові прапорці обгортки виглядають інакше"
s = s.replace(anchor, anchor + "OPT_ARGS+=(--net=a8-agents)\n", 1)
open(p, 'w').write(s)
PY
assert_exit "мутація 20: обгортка додає --net=a8-agents → 1" 1 "$mut" "шаблон чи файл ролі задає мережу контейнера"
cp "$REPO/$RUNNER" "$mut/$RUNNER"

# 21: повтор прапорця у збірці — останнє значення bridge.
python3 - "$mut/$TASKS_MAIN" <<'PY2'
import sys
p = sys.argv[1]
s = open(p).read()
anchor = "    docker build\n    --network host\n"
assert anchor in s, "фікстура застаріла: задача збірки образу виглядає інакше"
s = s.replace(anchor, anchor + "    --network bridge\n", 1)
open(p, 'w').write(s)
PY2
assert_exit "мутація 21: після --network host додано --network bridge → 1" 1 "$mut" "docker build без --network host"
cp "$REPO/$TASKS_MAIN" "$mut/$TASKS_MAIN"

# 22: docker кладе контейнери на інший міст, фільтр лишився на docker0.
DAEMON="infra/ansible/roles/a8/templates/daemon.json.j2"
python3 - "$mut/$DAEMON" <<'PY2'
import sys
p = sys.argv[1]
s = open(p).read()
anchor = '  "live-restore": true,\n'
assert anchor in s, "фікстура застаріла: daemon.json.j2 виглядає інакше"
s = s.replace(anchor, '  "bridge": "br-a8",\n' + anchor, 1)
open(p, 'w').write(s)
PY2
assert_exit "мутація 22: daemon.json задає \"bridge\": \"br-a8\" → 1" 1 "$mut" "міст egress-фільтра"
cp "$REPO/$DAEMON" "$mut/$DAEMON"

# 23: обгортку ставить інший шаблон, а перевіряється старий.
python3 - "$mut/$TASKS_MAIN" <<'PY2'
import sys
p = sys.argv[1]
s = open(p).read()
anchor = "    src: a8-run-agent.sh.j2\n    dest: /usr/local/bin/a8-run-agent\n"
assert anchor in s, "фікстура застаріла: задача встановлення обгортки виглядає інакше"
s = s.replace(anchor, "    src: a8-run-agent-host.sh.j2\n    dest: /usr/local/bin/a8-run-agent\n", 1)
open(p, 'w').write(s)
PY2
assert_exit "мутація 23: обгортку ставить інший шаблон → 1" 1 "$mut" "обгортку ставить не шаблон"
cp "$REPO/$TASKS_MAIN" "$mut/$TASKS_MAIN"

# Мутації 24–27 — інваріант 11, uv sync агента = uv sync CI.
TICK="infra/ansible/roles/a8/templates/a8-tick.sh.j2"
VERIFY="infra/ansible/roles/a8/tasks/verify.yml"
AUTORUN="tools/scripts/autorun.sh"

# 24: тік знову ставить без dev — рівно стан до 2026-09-29.
python3 - "$mut/$TICK" <<'PY2'
import sys
p = sys.argv[1]
s = open(p).read()
anchor = "bash -c 'cd workers/cad && uv sync --extra dev'"
assert anchor in s, "фікстура застаріла: крок uv sync у тіку виглядає інакше"
s = s.replace(anchor, "bash -c 'cd workers/cad && uv sync'", 1)
open(p, 'w').write(s)
PY2
assert_exit "мутація 24: тік — голий uv sync → 1" 1 "$mut" "a8-tick.sh.j2"
cp "$REPO/$TICK" "$mut/$TICK"

# 25: V18c без dev — V18e падає на «Failed to spawn: pytest».
python3 - "$mut/$VERIFY" <<'PY2'
import sys
p = sys.argv[1]
s = open(p).read()
anchor = "(cd workers/cad && uv sync --extra dev --quiet)"
assert anchor in s, "фікстура застаріла: V18c виглядає інакше"
s = s.replace(anchor, "(cd workers/cad && uv sync --quiet)", 1)
open(p, 'w').write(s)
PY2
assert_exit "мутація 25: V18c — uv sync --quiet без dev → 1" 1 "$mut" "verify.yml"
cp "$REPO/$VERIFY" "$mut/$VERIFY"

# 26: локальний автономний прогін без dev.
python3 - "$mut/$AUTORUN" <<'PY2'
import sys
p = sys.argv[1]
s = open(p).read()
anchor = '(cd "$WT_DIR/workers/cad" && uv sync --extra dev)'
assert anchor in s, "фікстура застаріла: крок uv sync в autorun.sh виглядає інакше"
s = s.replace(anchor, '(cd "$WT_DIR/workers/cad" && uv sync)', 1)
open(p, 'w').write(s)
PY2
assert_exit "мутація 26: autorun.sh — голий uv sync → 1" 1 "$mut" "autorun.sh"
cp "$REPO/$AUTORUN" "$mut/$AUTORUN"

# 27: CI додав extra, роль — ні. Порушень три (тік, V18c, autorun.sh), тож
# перевіряємо код і текст, без вимоги «рівно одне».
sed -i 's/run: uv sync --extra dev$/run: uv sync --extra dev --extra docs/' "$mut/.github/workflows/ci.yml"
grep -q 'uv sync --extra dev --extra docs' "$mut/.github/workflows/ci.yml" ||
  { echo "✗ фікстура застаріла: у ci.yml немає 'run: uv sync --extra dev'"; fail=1; }
assert_exit "мутація 27: у CI нове extra, в агента немає → 1" 1 "$mut"
# Рівно три порушення, і кожне — в іншому місці (знайшов рецензент agy,
# Gemini 3.8 Flash, PR #148: без цього мовчазний пропуск двох файлів лишав би
# мутацію зеленою).
grep -qF "порушено (3):" "$tmproot/out" ||
  { echo "✗ мутація 27: очікував рівно три порушення"; sed 's/^/    /' "$tmproot/out"; fail=1; }
for where in a8-tick.sh.j2 verify.yml autorun.sh; do
  grep -F "uv sync без '--extra docs'" "$tmproot/out" | grep -qF "$where" ||
    { echo "✗ мутація 27: немає порушення про --extra docs у $where"; fail=1; }
done
cp "$REPO/.github/workflows/ci.yml" "$mut/.github/workflows/ci.yml"

# Мутації 28–34 — інваріанти 12–13, docker без IPv6 і живий вимір фільтра.
DAEMON_T="infra/ansible/roles/a8/templates/daemon.json.j2"
DEFAULTS="infra/ansible/roles/a8/defaults/main.yml"
VERIFY_Y="infra/ansible/roles/a8/tasks/verify.yml"

# 28: docker вмикає IPv6 — агент обходить IPv4-фільтр.
python3 - "$mut/$DAEMON_T" <<'PY2'
import sys
p = sys.argv[1]; s = open(p).read()
anchor = '  "live-restore": true,\n'
assert anchor in s, "фікстура застаріла: daemon.json.j2 виглядає інакше"
s = s.replace(anchor, '  "ipv6": true,\n' + anchor, 1)
open(p, "w").write(s)
PY2
assert_exit "мутація 28: daemon.json вмикає IPv6 → 1" 1 "$mut" "daemon.json вмикає IPv6"
cp "$REPO/$DAEMON_T" "$mut/$DAEMON_T"

# 29: ціль проби потрапила в allowlist — REACHED агента стає нормою.
python3 - "$mut/$DEFAULTS" <<'PY2'
import sys
p = sys.argv[1]; s = open(p).read()
anchor = "  - pypi.org # uv\n"
assert anchor in s, "фікстура застаріла: a8_egress_domains виглядає інакше"
s = s.replace(anchor, anchor + "  - deb.debian.org # apt\n", 1)
open(p, "w").write(s)
PY2
assert_exit "мутація 29: ціль проби дописано в allowlist → 1" 1 "$mut" "є в a8_egress_domains"
cp "$REPO/$DEFAULTS" "$mut/$DEFAULTS"

# 30: проба знову без явного IPv4.
python3 - "$mut/$VERIFY_Y" <<'PY2'
import sys
p = sys.argv[1]; s = open(p).read()
anchor = "getent ahostsv4 {{ a8_egress_probe_host }}"
assert s.count(anchor) == 1, "фікстура застаріла: зонд V20a виглядає інакше"
s = s.replace(anchor, "getent hosts {{ a8_egress_probe_host }}")
open(p, "w").write(s)
PY2
assert_exit "мутація 30: V20a — getent hosts замість ahostsv4 → 1" 1 "$mut" "getent ahostsv4"
cp "$REPO/$VERIFY_Y" "$mut/$VERIFY_Y"

# 31: контроль без мережі хоста — BLOCKED агента нічого не доводить.
python3 - "$mut/$VERIFY_Y" <<'PY2'
import sys
p = sys.argv[1]; s = open(p).read()
anchor = "      - --rm\n      - --network\n      - host\n"
assert anchor in s, "фікстура застаріла: V20b виглядає інакше"
s = s.replace(anchor, "      - --rm\n", 1)
open(p, "w").write(s)
PY2
assert_exit "мутація 31: V20b без --network host → 1" 1 "$mut" "контроль без --network host"
cp "$REPO/$VERIFY_Y" "$mut/$VERIFY_Y"

# 32: контроль друкує маркери сам, а не виконує зонд — V20c завжди зелений.
python3 - "$mut/$VERIFY_Y" <<'PY2'
import sys
p = sys.argv[1]; s = open(p).read()
anchor = "      - *a8_egress_probe\n"
assert s.count(anchor) == 1, "фікстура застаріла: V20b виглядає інакше"
s = s.replace(anchor, "      - echo @@DNS4_OK@@ @@EGRESS_REACHED@@\n", 1)
open(p, "w").write(s)
PY2
assert_exit "мутація 32: V20b друкує маркери замість зонда → 1" 1 "$mut" "бере не той самий зонд"
cp "$REPO/$VERIFY_Y" "$mut/$VERIFY_Y"

# 33: перевірку «агент НЕ дістав» знято — зелено навіть при дірі у фільтрі.
python3 - "$mut/$VERIFY_Y" <<'PY2'
import sys
p = sys.argv[1]; s = open(p).read()
anchor = "      - \"'@@EGRESS_REACHED@@' not in a8_v_egress_agent.stdout\"\n"
assert s.count(anchor) == 1, "фікстура застаріла: V20e виглядає інакше"
s = s.replace(anchor, "", 1)
open(p, "w").write(s)
PY2
assert_exit "мутація 33: з V20e знято «REACHED not in» → 1" 1 "$mut" "агент поза фільтром пройшов би"
cp "$REPO/$VERIFY_Y" "$mut/$VERIFY_Y"

# 34: контроль знову резолвить сам — може піти не на ту адресу, що агент.
python3 - "$mut/$VERIFY_Y" <<'PY2'
import sys
p = sys.argv[1]; s = open(p).read()
anchor = "  vars:\n    a8_egress_probe_host: \"{{ a8_v_egress_probe_ip }}\"\n"
assert s.count(anchor) == 1, "фікстура застаріла: V20b виглядає інакше"
s = s.replace(anchor, "", 1)
open(p, "w").write(s)
PY2
assert_exit "мутація 34: V20b резолвить ціль сам → 1" 1 "$mut" "іде не на адресу, яку пробував агент"
cp "$REPO/$VERIFY_Y" "$mut/$VERIFY_Y"

# Мутації 19a–d — інваріант 19, креденшали двох виконавців (PR-B #262).
RUNNER_T="infra/ansible/roles/a8/templates/a8-run-agent.sh.j2"
# 19a: токен Claude і в контейнер agy.
python3 - "$mut/$RUNNER_T" <<'PY2'
import sys
p = sys.argv[1]; s = open(p).read()
anchor = '    OPT_ARGS+=(-v "$A8_AGY_HOME:'
assert s.count(anchor) == 1, "фікстура застаріла: монтування теки agy виглядає інакше"
s = s.replace(anchor, '    OPT_ARGS+=(-e CLAUDE_CODE_OAUTH_TOKEN)\n' + anchor, 1)
open(p, "w").write(s)
PY2
assert_exit "мутація 19a: токен Claude у гілці gemini → 1" 1 "$mut" "передає CLAUDE_CODE_OAUTH_TOKEN поза гілкою claude"
cp "$REPO/$RUNNER_T" "$mut/$RUNNER_T"
# 19b: тека agy — і для claude.
python3 - "$mut/$RUNNER_T" <<'PY2'
import sys
p = sys.argv[1]; s = open(p).read()
anchor = 'case "${A8_EXECUTOR:-claude}" in\n'
assert s.count(anchor) == 1, "фікстура застаріла: вибір виконавця виглядає інакше"
s = s.replace(anchor, '[[ -n "${A8_AGY_HOME:-}" ]] && OPT_ARGS+=(-v "$A8_AGY_HOME:{{ a8_container_home }}/.gemini")\n' + anchor, 1)
open(p, "w").write(s)
PY2
assert_exit "мутація 19b: тека agy поза гілкою gemini → 1" 1 "$mut" "монтує теку agy поза гілкою gemini"
cp "$REPO/$RUNNER_T" "$mut/$RUNNER_T"
# 19c: gemini більше не відмовляє на токені Claude.
python3 - "$mut/$RUNNER_T" <<'PY2'
import re, sys
p = sys.argv[1]; s = open(p).read()
s2 = re.sub(r'(    if \[\[ -n "\$\{CLAUDE_CODE_OAUTH_TOKEN:-\}" \]\]; then\n(?:      [^\n]*\n)*?)      exit 2\n', r'\1', s, count=1)
assert s2 != s, "фікстура застаріла: відмова на токені виглядає інакше"
open(p, "w").write(s2)
PY2
assert_exit "мутація 19c: gemini не відмовляє на токені Claude → 1" 1 "$mut" "не відмовляє, коли в середовищі є CLAUDE_CODE_OAUTH_TOKEN"
cp "$REPO/$RUNNER_T" "$mut/$RUNNER_T"
# 19d: тека agy переїхала в container-home — її бачить і контейнер Claude.
DEF_M="infra/ansible/roles/a8/defaults/main.yml"
python3 - "$mut/$DEF_M" <<'PY2'
import re, sys
p = sys.argv[1]; s = open(p).read()
s2 = re.sub(r'^a8_agy_config_dir: .*$', 'a8_agy_config_dir: /home/agent/container-home/.gemini', s, count=1, flags=re.M)
assert s2 != s, "фікстура застаріла: a8_agy_config_dir виглядає інакше"
open(p, "w").write(s2)
PY2
assert_exit "мутація 19d: тека agy у container-home → 1" 1 "$mut" "лежить у a8_container_home"
cp "$REPO/$DEF_M" "$mut/$DEF_M"
# 19e: oauth2.googleapis.com прибрали з allowlist — agy у контейнері просить логін (V26g 2026-12-20).
python3 - "$mut/$DEF_M" <<'PY2'
import re, sys
p = sys.argv[1]; s = open(p).read()
s2 = re.sub(r'^  - oauth2\.googleapis\.com\b.*\n', '', s, count=1, flags=re.M)
assert s2 != s, "фікстура застаріла: oauth2.googleapis.com у a8_egress_domains виглядає інакше"
open(p, "w").write(s2)
PY2
assert_exit "мутація 19e: oauth2.googleapis.com поза allowlist → 1" 1 "$mut" "oauth2.googleapis.com немає в a8_egress_domains"
cp "$REPO/$DEF_M" "$mut/$DEF_M"
# 19f: те саме з lh3 — agy виходить до виклику моделі (пілот #248, 2026-12-23).
python3 - "$mut/$DEF_M" <<'PY2'
import re, sys
p = sys.argv[1]; s = open(p).read()
s2 = re.sub(r'^  - lh3\.googleusercontent\.com\b.*\n', '', s, count=1, flags=re.M)
assert s2 != s, "фікстура застаріла: lh3.googleusercontent.com у a8_egress_domains виглядає інакше"
open(p, "w").write(s2)
PY2
assert_exit "мутація 19f: lh3.googleusercontent.com поза allowlist → 1" 1 "$mut" "lh3.googleusercontent.com немає в a8_egress_domains"
cp "$REPO/$DEF_M" "$mut/$DEF_M"

# Мутації 35–37 — інваріант 14, prune docker не чіпає образ агента (issue #117).
PRUNE_T="infra/ansible/roles/a8/templates/docker-prune.service.j2"
AGENT_DF="infra/ansible/roles/a8/files/agent.Dockerfile"
TASKS_M="infra/ansible/roles/a8/tasks/main.yml"

# 35: prune знову без фільтра мітки — рівно ручний юніт, що 2026-10-11 видалив образ.
python3 - "$mut/$PRUNE_T" <<'PY2'
import sys
p = sys.argv[1]; s = open(p).read()
anchor = ' --filter "label!=hart.keep=true"'
assert s.count(anchor) == 1, "фікстура застаріла: ExecStart docker-prune виглядає інакше"
s = s.replace(anchor, "", 1)
open(p, "w").write(s)
PY2
assert_exit "мутація 35: prune без фільтра мітки → 1" 1 "$mut" "prune без --filter"
cp "$REPO/$PRUNE_T" "$mut/$PRUNE_T"

# 36: Dockerfile без мітки — prune не відрізнить образ агента від сміття.
python3 - "$mut/$AGENT_DF" <<'PY2'
import sys
p = sys.argv[1]; s = open(p).read()
anchor = "\nLABEL hart.keep=true\n"
assert s.count(anchor) == 1, "фікстура застаріла: LABEL в agent.Dockerfile виглядає інакше"
s = s.replace(anchor, "\n", 1)
open(p, "w").write(s)
PY2
assert_exit "мутація 36: agent.Dockerfile без LABEL hart.keep=true → 1" 1 "$mut" "немає LABEL hart.keep=true"
cp "$REPO/$AGENT_DF" "$mut/$AGENT_DF"

# 37: роль більше не ставить юніти prune — таймер знову живе лише на машині.
python3 - "$mut/$TASKS_M" <<'PY2'
import sys
p = sys.argv[1]; s = open(p).read()
anchor = "    - docker-prune.service\n    - docker-prune.timer\n"
assert s.count(anchor) == 1, "фікстура застаріла: задача юнітів prune виглядає інакше"
s = s.replace(anchor, "    - a8-tick.service\n", 1)
s = s.replace("name: docker-prune.timer", "name: a8-tick.timer")
open(p, "w").write(s)
PY2
assert_exit "мутація 37: роль не ставить юніти prune → 1" 1 "$mut"
grep -qF "жодна задача ролі не ставить docker-prune.service" "$tmproot/out" ||
  { echo "✗ мутація 37: немає порушення «жодна задача ролі не ставить docker-prune.service»"; sed 's/^/    /' "$tmproot/out"; fail=1; }
cp "$REPO/$TASKS_M" "$mut/$TASKS_M"

# Мутації 37a–b — інваріант 18 (#302 D): backstop без шаблону a8-*; роль ставить
# на хост новий скрипт з tools/scripts, якого backstop не знає.
FPS_T="tools/scripts/check-forbidden-paths.sh"
python3 - "$mut/$FPS_T" <<'PY2'
import sys
p = sys.argv[1]; s = open(p).read()
old = "  '^tools/scripts/a8-[^/]*$'\n"
assert s.count(old) == 1, "фікстура застаріла: шаблон a8-* у backstop'і виглядає інакше"
open(p, "w").write(s.replace(old, "", 1))
PY2
# Порушень кілька (по одному на скрипт ролі) — тож код і назву перевіряємо окремо.
assert_exit "мутація 37a/інв.18: backstop без tools/scripts/a8-* → 1" 1 "$mut"
grep -qF "роль ставить tools/scripts/a8-git-lib.sh на хост, а check-forbidden-paths.sh його не забороняє" "$tmproot/out" ||
  { echo "✗ мутація 37a/інв.18: порушення не називає a8-git-lib.sh"; sed 's/^/    /' "$tmproot/out"; fail=1; }
cp "$REPO/$FPS_T" "$mut/$FPS_T"
cat >>"$mut/$TASKS_M" <<'YML'

- name: Install a new host helper
  ansible.builtin.copy:
    src: "{{ playbook_dir }}/../../tools/scripts/host-helper.sh"
    dest: /usr/local/lib/a8/host-helper.sh
    mode: "0755"
YML
assert_exit "мутація 37b/інв.18: роль ставить tools/scripts/host-helper.sh поза backstop'ом → 1" 1 "$mut" "роль ставить tools/scripts/host-helper.sh на хост"
cp "$REPO/$TASKS_M" "$mut/$TASKS_M"
# 37c (рецензія Flash PR #277): backstop без tools/agy — шаблон профілю виконавця
# роль ставить на хост з tools/agy, не з tools/scripts; інваріант мусить його бачити.
python3 - "$mut/$FPS_T" <<'PY2'
import sys
p = sys.argv[1]; s = open(p).read()
old = "  '^tools/agy(/|$)'\n"
assert s.count(old) == 1, "фікстура застаріла: шаблон tools/agy у backstop'і виглядає інакше"
open(p, "w").write(s.replace(old, "", 1))
PY2
# Профілів два (виконавець і оркестратор), тож порушень два — назвати має обидва.
assert_exit "мутація 37c/інв.18: backstop без tools/agy → 1" 1 "$mut"
for profile in executor orchestrator; do
  grep -qF "роль ставить tools/agy/$profile-permissions.json на хост" "$tmproot/out" ||
    { echo "✗ мутація 37c/інв.18: порушення не називає профіль «$profile»"; sed 's/^/    /' "$tmproot/out"; fail=1; }
done
cp "$REPO/$FPS_T" "$mut/$FPS_T"
# 37d–g (контрприклад Argon №5, PR #277): форми src, яких розбирач не знає, —
# fail closed, а не «нічого не знайшов». Кожна — окремим блоком у кінці задач.
inv18_form() { # inv18_form <назва> <очікуваний фрагмент> <yaml-блок>
  cp "$REPO/$TASKS_M" "$mut/$TASKS_M"
  printf '\n%s\n' "$3" >>"$mut/$TASKS_M"
  # Порушень може бути й два (item.<поле> бачить і розбирач вище) — тож код і
  # назву перевіряємо окремо, як у 37a.
  assert_exit "мутація $1/інв.18 → 1" 1 "$mut"
  grep -qF "$2" "$tmproot/out" ||
    { echo "✗ мутація $1/інв.18: порушення не називає «$2»"; sed 's/^/    /' "$tmproot/out"; fail=1; }
  cp "$REPO/$TASKS_M" "$mut/$TASKS_M"
}
inv18_form "37d: src блоковим скаляром" "src блоковим скаляром" '- name: Install a helper
  ansible.builtin.copy:
    src: >-
      {{ playbook_dir }}/../../tools/agy/extra.json
    dest: /usr/local/lib/a8/extra.json'
inv18_form "37e: src через role_path" "src з tools/ у формі, яку інваріант 18 не розбирає" '- name: Install a helper
  ansible.builtin.copy:
    src: "{{ role_path }}/../../../../tools/agy/extra.json"
    dest: /usr/local/lib/a8/extra.json'
inv18_form "37f: src через item.<поле>" "src з tools/ через item.<поле>" '- name: Install helpers
  ansible.builtin.copy:
    src: "{{ playbook_dir }}/../../tools/{{ item.src }}"
    dest: "{{ item.dest }}"
  loop:
    - { src: agy/extra.json, dest: /usr/local/lib/a8/extra.json }'
inv18_form "37g: src з {{ item }} через with_items" "src з tools/ через {{ item }} без loop:" '- name: Install helpers
  ansible.builtin.copy:
    src: "{{ playbook_dir }}/../../tools/agy/{{ item }}"
    dest: /usr/local/lib/a8/
  with_items:
    - extra.json'

# Мутації 38–39 — інваріант 15, ключ оркестратора (#231).
# 38: ключ без restrict — pty і forwarding.
python3 - "$mut/$TASKS_M" <<'PY2'
import sys
p = sys.argv[1]; s = open(p).read()
anchor = "line: 'restrict,command=\"/usr/local/bin/a8-ctl\" "
assert s.count(anchor) == 1, "фікстура застаріла: рядок ключа a8-ctl виглядає інакше"
s = s.replace(anchor, "line: 'command=\"/usr/local/bin/a8-ctl\" ", 1)
open(p, "w").write(s)
PY2
assert_exit "мутація 38: ключ a8-ctl без restrict → 1" 1 "$mut" "без restrict"
cp "$REPO/$TASKS_M" "$mut/$TASKS_M"

# 39: ключ без command= — повна оболонка agent.
python3 - "$mut/$TASKS_M" <<'PY2'
import sys
p = sys.argv[1]; s = open(p).read()
anchor = "line: 'restrict,command=\"/usr/local/bin/a8-ctl\" "
assert s.count(anchor) == 1, "фікстура застаріла: рядок ключа a8-ctl виглядає інакше"
s = s.replace(anchor, "line: 'restrict ", 1)
open(p, "w").write(s)
PY2
assert_exit "мутація 39: ключ a8-ctl без command= → 1" 1 "$mut" "без command="
cp "$REPO/$TASKS_M" "$mut/$TASKS_M"

# Мутації 39a–b — інваріант 17 (#301 п.3): ключ у group_vars обрізано; assert ролі
# знову зі старим виразом, що пропускав короткий base64.
python3 - "$mut/infra/ansible/group_vars/a8.yml" <<'PY2'
import re, sys
p = sys.argv[1]; s = open(p).read()
s2 = re.sub(r'^(a8_ctl_pubkey: "ssh-ed25519 )\S+', r'\1AAAA', s, count=1, flags=re.M)
assert s2 != s, "фікстура застаріла: a8_ctl_pubkey у group_vars виглядає інакше"
open(p, "w").write(s2)
PY2
assert_exit "мутація 39a: ключ a8-ctl у group_vars обрізано → 1" 1 "$mut" "не проходить a8_ctl_pubkey_re"
cp "$REPO/infra/ansible/group_vars/a8.yml" "$mut/infra/ansible/group_vars/a8.yml"
python3 - "$mut/$TASKS_M" <<'PY2'
import sys
p = sys.argv[1]; s = open(p).read()
old = "      - item is match(a8_ctl_pubkey_re)\n"
assert s.count(old) == 1, "фікстура застаріла: assert ключа a8-ctl виглядає інакше"
s = s.replace(old, "      - item is match('^(ssh-ed25519|ssh-rsa) [A-Za-z0-9+/]+=* ?[^\\n\\r]*$')\n", 1)
open(p, "w").write(s)
PY2
assert_exit "мутація 39b: assert ключа зі старим виразом → 1" 1 "$mut" "assert ключа a8-ctl не через a8_ctl_pubkey_re"
cp "$REPO/$TASKS_M" "$mut/$TASKS_M"

# Мутації 40–… — інваріант 16, git на хості не виконує підкладене контейнером (#276).
# Кожна ламає один захист чинної ролі; скрипт мусить назвати саме його.
RUN_T="infra/ansible/roles/a8/templates/a8-run-agent.sh.j2"
TICK_T="infra/ansible/roles/a8/templates/a8-tick.sh.j2"
GIT_LIB_T="tools/scripts/a8-git-lib.sh"
REQUEUE_T="tools/scripts/a8-requeue.sh"
mut16() { # mut16 <назва> <файл відносно кореня> <було> <стало> <очікуване порушення>
  python3 - "$mut/$2" "$3" "$4" <<'PY2'
import sys
p, old, new = sys.argv[1:4]
s = open(p).read()
assert s.count(old) == 1, "фікстура застаріла: " + old[:60]
open(p, "w").write(s.replace(old, new, 1))
PY2
  assert_exit "мутація 16/#276: $1 → 1" 1 "$mut"
  grep -qF -- "$5" "$tmproot/out" ||
    { echo "✗ мутація 16/#276: $1 — немає порушення «$5»"; sed 's/^/    /' "$tmproot/out"; fail=1; }
  cp "$REPO/$2" "$mut/$2"
}

# 16a — обгортка.
mut16 ".git/config без :ro" "$RUN_T" '-v "$GITDIR/config:$GITDIR/config:ro"' '-v "$GITDIR/config:$GITDIR/config"' \
  "не монтує .git/config головного клону з :ro"
mut16 ".git/hooks без :ro" "$RUN_T" '-v "$GITDIR/hooks:$GITDIR/hooks:ro"' '-v "$GITDIR/hooks:$GITDIR/hooks"' \
  "не монтує .git/hooks головного клону з :ro"
mut16 "немає відмови, коли шляху немає" "$RUN_T" '  exit 1
fi
RO_ARGS+=(-v "$GITDIR:$GITDIR"' 'fi
RO_ARGS+=(-v "$GITDIR:$GITDIR"' "не відмовляє (немає exit ≠ 0)"
mut16 "відмова без перевірки симлінка config" "$RUN_T" '-f "$GITDIR/config" && ! -L "$GITDIR/config" &&' '-f "$GITDIR/config" &&' \
  "немає перевірки '! -L \"\$GITDIR/config\"'"
mut16 ".git не bind onto self" "$RUN_T" 'RO_ARGS+=(-v "$GITDIR:$GITDIR" -v "$GITDIR/config' 'RO_ARGS+=(-v "$GITDIR/config' \
  "не монтує саму .git (bind onto self)"
mut16 ".git/worktrees не bind onto self" "$RUN_T" '-v "$GITDIR/worktrees:$GITDIR/worktrees"' '-v "$GITDIR/wt-skip:x"' \
  "не монтує .git/worktrees (bind onto self)"

# 16c — кожен ключ hgit окремо (у спільному a8-git-lib.sh, #291): частину з них
# жоден динамічний сценарій спрацювати не змусить, і тоді цей рядок — єдине, що їх тримає.
for kv in core.hooksPath=/dev/null core.fsmonitor=false core.sshCommand=ssh core.askPass= credential.helper= \
  diff.external= core.pager=cat core.editor=false core.gitProxy= protocol.ext.allow=never core.alternateRefsCommand= \
  core.commitGraph=false gc.auto=0 maintenance.auto=false; do
  mut16 "hgit без -c $kv" "$GIT_LIB_T" "  -c $kv
" "" "HGIT_SAFE без -c $kv"
done
mut16 "fetch без --upload-pack" "$TICK_T" 'hgit fetch --quiet --upload-pack=git-upload-pack' 'hgit fetch --quiet' \
  "hgit fetch без --upload-pack=git-upload-pack"
mut16 "push без --receive-pack" "$TICK_T" 'hgit push --receive-pack=git-receive-pack origin' 'hgit push origin' \
  "hgit push без --receive-pack=git-receive-pack"
# #291: requeue і queue теж ходять у git тільки через hgit; fetch requeue — з --upload-pack.
mut16 "requeue git повз hgit" "$REQUEUE_T" 'hgit rev-parse --git-dir' 'git -C "$A8_REPO_DIR" rev-parse --git-dir' \
  "a8-requeue: git поза обгорткою hgit"
mut16 "requeue fetch без --upload-pack" "$REQUEUE_T" 'hgit fetch --quiet --upload-pack=git-upload-pack origin main' \
  'hgit fetch --quiet origin main' "a8-requeue: hgit fetch без --upload-pack=git-upload-pack"
mut16 "queue git повз hgit" "tools/scripts/a8-queue.sh" 'hgit show-ref --verify --quiet "refs/heads/ai/$id"' \
  'git -C "$A8_REPO_DIR" show-ref --verify --quiet "refs/heads/ai/$id"' "a8-queue: git поза обгорткою hgit"

# 16b — git поза hgit, git у worktree, обгортка без GIT_NO_REPLACE_OBJECTS.
mut16 "push знову з worktree" "$TICK_T" '      hgit push --receive-pack=git-receive-pack origin "$tip' \
  '      git -C "$wt" push origin "$tip' "git поза обгорткою hgit"
mut16 "diff знову з worktree" "$TICK_T" 'changed="$(hgit diff -z' 'changed="$(git --no-replace-objects -C "$wt" diff -z' \
  'git із -C "$wt"'
mut16 "deploy_key push повз hgit" "$TICK_T" '      hgit push --receive-pack=git-receive-pack "$A8_PUSH_SSH_URL"' \
  '      git -C "$A8_REPO_DIR" push "$A8_PUSH_SSH_URL"' "git поза обгорткою hgit"
mut16 "V18d знову голим git на хості" "infra/ansible/roles/a8/tasks/verify.yml" '      ansible.builtin.shell: >-
        . /usr/local/lib/a8/a8-git-lib.sh
        && hgit worktree remove --force {{ a8_worktrees_dir }}/verify-cad
      args:
        executable: /bin/bash
      environment: *a8_v_hgit_env' '      ansible.builtin.command:
        argv:
          - git
          - -C
          - "{{ a8_repo_dir }}"
          - worktree
          - remove
          - --force
          - "{{ a8_worktrees_dir }}/verify-cad"' \
  "git на хості поза hgit (#291, #302 E)"
# 16b (yml), #302 E — інші форми голого git у задачах ролі: shell-рядок, flow-список
# argv, sudo перед git, повний шлях, модуль ansible.builtin.git.
V18D_TAIL='      args:
        executable: /bin/bash
      environment: *a8_v_hgit_env'
V18D_OK="      ansible.builtin.shell: >-
        . /usr/local/lib/a8/a8-git-lib.sh
        && hgit worktree remove --force {{ a8_worktrees_dir }}/verify-cad
$V18D_TAIL"
mut16 "V18d: shell: git …" "$VERIFY_Y" "$V18D_OK" '      ansible.builtin.shell: >-
        git -C {{ a8_repo_dir }} worktree remove --force {{ a8_worktrees_dir }}/verify-cad
'"$V18D_TAIL" "git на хості поза hgit (#291, #302 E)"
mut16 "V18d: argv: [git, …]" "$VERIFY_Y" "$V18D_OK" '      ansible.builtin.command:
        argv: [git, -C, "{{ a8_repo_dir }}", worktree, prune]
'"$V18D_TAIL" "git на хості поза hgit (#291, #302 E)"
mut16 "V18d: sudo -u agent git" "$VERIFY_Y" "$V18D_OK" '      ansible.builtin.shell: >-
        sudo -u agent git -C {{ a8_repo_dir }} worktree prune
'"$V18D_TAIL" "git на хості поза hgit (#291, #302 E)"
mut16 "V18d: /usr/bin/git" "$VERIFY_Y" "$V18D_OK" '      ansible.builtin.command:
        cmd: /usr/bin/git -C {{ a8_repo_dir }} worktree prune
'"$V18D_TAIL" "git на хості поза hgit (#291, #302 E)"
mut16 "V18d: модуль ansible.builtin.git" "$VERIFY_Y" "$V18D_OK" '      ansible.builtin.git:
        repo: "{{ a8_repo_dir }}"
        dest: /tmp/x
'"$V18D_TAIL" "модуль git"
mut16 "hgit без GIT_NO_REPLACE_OBJECTS" "$GIT_LIB_T" '    GIT_NO_REPLACE_OBJECTS=1 git "${HGIT_SAFE[@]}"' '    git "${HGIT_SAFE[@]}"' \
  "git без GIT_NO_REPLACE_OBJECTS=1"

# 16d — core.hooksPath контейнера: прибрано зовсім (pnpm install упреться в
# .git/hooks :ro) або на /tmp (git commit агента й check-hook-loud — без хуків).
mut16 "контейнер без core.hooksPath" "$RUN_T" '  -e GIT_CONFIG_KEY_0=core.hooksPath \
' '' "без -e GIT_CONFIG_KEY_0=core.hooksPath"
mut16 "core.hooksPath контейнера на /tmp" "$RUN_T" 'GIT_CONFIG_VALUE_0="{{ a8_container_home }}/.a8-git-hooks"' \
  'GIT_CONFIG_VALUE_0="/tmp/a8-hooks"' 'без -e GIT_CONFIG_VALUE_0="{{ a8_container_home }}/'

# 16e — V23b не звіряє .git/hooks до і після pnpm install агента.
mut16 "V23b без звірки .git/hooks" "$VERIFY_Y" ' && echo HOOKS_UNCHANGED &&' ' &&' "pnpm install агента в контейнері не змінює .git/hooks"

# 16e — зонд V23a знову через `touch <файл>/…` (хибне «RO»).
mut16 "V23a пише в config як у теку" "$VERIFY_Y" 'if : >> "{{ a8_repo_dir }}/.git/config" 2>/dev/null; then' \
  'if touch "{{ a8_repo_dir }}/.git/config/.a8probe" 2>/dev/null; then' "дає ENOTDIR при будь-яких правах"

# Мутації S3a — власний клон і ключ a8-ctl оркестратора на A8 (ADR-044 п.2–3).
# Виняток 16b рівно такий вузький, як описано: без become_user orchestrator, з
# текою агента чи модулем git — знову порушення; інваріант 20 — порядок і джерело
# ключа. mut16 вимагає рівно одне порушення з потрібним текстом.
DEF_T="infra/ansible/roles/a8/defaults/main.yml"
OKEY_T="infra/ansible/roles/a8/tasks/orchestrator-key.yml"
CLONE_OK='      - "{{ a8_orch_repo_dir }}"
    creates: "{{ a8_orch_repo_dir }}/.git"
    chdir: "{{ a8_orch_home }}"
  become: true
  become_user: "{{ a8_orch_user }}"'
mut16 "S3a: клон orchestrator без become_user" "$TASKS_M" "$CLONE_OK" '      - "{{ a8_orch_repo_dir }}"
    creates: "{{ a8_orch_repo_dir }}/.git"
    chdir: "{{ a8_orch_home }}"' "git на хості поза hgit (#291, #302 E)"
mut16 "S3a: клон від orchestrator, але в теку агента" "$TASKS_M" "$CLONE_OK" '      - "{{ a8_repo_dir }}"
    creates: "{{ a8_orch_repo_dir }}/.git"
    chdir: "{{ a8_orch_home }}"
  become: true
  become_user: "{{ a8_orch_user }}"' "git на хості поза hgit (#291, #302 E)"
mut16 "S3a: від orchestrator — у /home/agent" "$TASKS_M" "$CLONE_OK" '      - /home/agent/x
    creates: "{{ a8_orch_repo_dir }}/.git"
    chdir: "{{ a8_orch_home }}"
  become: true
  become_user: "{{ a8_orch_user }}"' "git на хості поза hgit (#291, #302 E)"
mut16 "S3a: become_user agent замість orchestrator" "$TASKS_M" "$CLONE_OK" '      - "{{ a8_orch_repo_dir }}"
    creates: "{{ a8_orch_repo_dir }}/.git"
    chdir: "{{ a8_orch_home }}"
  become: true
  become_user: "{{ a8_agent_user }}"' "git на хості поза hgit (#291, #302 E)"
mut16 "S3a: модуль git від orchestrator" "$TASKS_M" '  ansible.builtin.command:
    argv:
      - git
      - -c
      - core.hooksPath=/dev/null
      - clone
      - --quiet
      - "{{ a8_orch_repo_url }}"
      - "{{ a8_orch_repo_dir }}"
    creates: "{{ a8_orch_repo_dir }}/.git"
    chdir: "{{ a8_orch_home }}"' '  ansible.builtin.git:
    repo: "{{ a8_orch_repo_url }}"
    dest: "{{ a8_orch_repo_dir }}"' "модуль git"
mut16 "S3a: become_user orchestrator без become: true (git від root)" "$TASKS_M" "$CLONE_OK" '      - "{{ a8_orch_repo_dir }}"
    creates: "{{ a8_orch_repo_dir }}/.git"
    chdir: "{{ a8_orch_home }}"
  become_user: "{{ a8_orch_user }}"' "git на хості поза hgit (#291, #302 E)"
mut16 "S3a: become: false з become_user orchestrator" "$TASKS_M" "$CLONE_OK" '      - "{{ a8_orch_repo_dir }}"
    creates: "{{ a8_orch_repo_dir }}/.git"
    chdir: "{{ a8_orch_home }}"
  become: false
  become_user: "{{ a8_orch_user }}"' "git на хості поза hgit (#291, #302 E)"
mut16 "S3a: від orchestrator — у теку журналів агента" "$TASKS_M" "$CLONE_OK" '      - "{{ a8_logs_dir }}/x"
    creates: "{{ a8_orch_repo_dir }}/.git"
    chdir: "{{ a8_orch_home }}"
  become: true
  become_user: "{{ a8_orch_user }}"' "git на хості поза hgit (#291, #302 E)"
mut16 "S3a: slurp ключа з теки orchestrator" "$OKEY_T" '    src: "{{ a8_orch_ctl_dir }}/id_ed25519.pub"' \
  '    src: "{{ a8_orch_home }}/.ssh/id_ed25519.pub"' "джерело ключа оркестратора не root-файл"
mut16 "S3a: другий slurp перекриває перший" "$OKEY_T" '  register: a8_orch_ctl_pub
' '  register: a8_orch_ctl_pub

- name: second
  ansible.builtin.slurp:
    src: /home/orchestrator/k.pub
  register: a8_orch_ctl_pub
' "джерело ключа оркестратора не root-файл"
mut16 "S3a: група orchestrator не створюється перед користувачем" "$TASKS_M" '- name: Ensure the orchestrator group exists
  # Перед користувачем: `user` з явним `group:` групи не створює і на чистій машині
  # падає «Group … does not exist» (рецензія дельти #354, п.1).
  ansible.builtin.group:
    name: "{{ a8_orch_user }}"
    state: present

' '' "без задачі ansible.builtin.group перед ним"
mut16 "S3a: задача групи — для іншої групи" "$TASKS_M" '  ansible.builtin.group:
    name: "{{ a8_orch_user }}"
    state: present' '  ansible.builtin.group:
    name: other
    state: present' "без задачі ansible.builtin.group перед ним"
# Інваріант 21 — помічник довіри оркестратора від orchestrator, не від root (hart-inbox #35).
TRUST_RUN='  changed_when: "'"'"'CHANGED'"'"' in a8_orch_trust.stdout"
  become: true
  become_user: "{{ a8_orch_user }}"'
mut16 "21: помічник довіри від root" "$TASKS_M" "$TRUST_RUN" '  changed_when: "'"'"'CHANGED'"'"' in a8_orch_trust.stdout"' "a8-orch-trust запускається не від orchestrator"
mut16 "21: помічник довіри з become: false" "$TASKS_M" "$TRUST_RUN" '  changed_when: "'"'"'CHANGED'"'"' in a8_orch_trust.stdout"
  become: false
  become_user: "{{ a8_orch_user }}"' "a8-orch-trust запускається не від orchestrator"
mut16 "21: помічник довіри від іншого користувача" "$TASKS_M" "$TRUST_RUN" '  changed_when: "'"'"'CHANGED'"'"' in a8_orch_trust.stdout"
  become: true
  become_user: "{{ a8_agent_user }}"' "a8-orch-trust запускається не від orchestrator"
mut16 "S3a: a8_ctl_pubkeys без локального ключа" "$DEF_T" \
  "a8_ctl_pubkeys: \"{{ [a8_ctl_pubkey, a8_ctl_local_pubkey] | map('trim') | select | list }}\"" \
  "a8_ctl_pubkeys: \"{{ [a8_ctl_pubkey] | map('trim') | select | list }}\"" "a8_ctl_pubkeys не з [a8_ctl_pubkey, a8_ctl_local_pubkey]"
mut16 "S3a: ключ не з root-файла" "$OKEY_T" 'a8_ctl_local_pubkey: "{{ a8_orch_ctl_pub.content | b64decode | trim }}"' \
  'a8_ctl_local_pubkey: "{{ lookup(\"file\", \"/home/orchestrator/.ssh/id_ed25519.pub\") }}"' "немає set_fact a8_ctl_local_pubkey з root-файла .pub"
mut16 "S3a: verify без імпорту ключа перед V22j" "$VERIFY_Y" '- name: V22h2 — the local orchestrator key joins a8_ctl_pubkeys (same file as main.yml)
  ansible.builtin.import_tasks: orchestrator-key.yml
' '' "не перед V22j"
# Імпорт після відкликання: переносимо його блок у кінець main.yml.
IMP_BLK='- name: Read the local orchestrator key into a8_ctl_local_pubkey
  ansible.builtin.import_tasks: orchestrator-key.yml
'
mut16 "S3a: імпорт ключа прибрано з main.yml" "$TASKS_M" "$IMP_BLK" '' "import orchestrator-key.yml (—)"
python3 - "$mut/$TASKS_M" "$IMP_BLK" <<'PY2'
import sys
p, blk = sys.argv[1:3]
s = open(p).read()
assert s.count(blk) == 1, "фікстура застаріла: імпорт ключа оркестратора"
open(p, "w").write(s.replace(blk, "", 1) + "\n" + blk)
PY2
assert_exit "мутація S3a: імпорт ключа в кінці main.yml, після відкликання → 1" 1 "$mut" "порушено — роль не поставить або сама відкличе"
cp "$REPO/$TASKS_M" "$mut/$TASKS_M"
printf '%s\n' 'a8_ctl_local_pubkey: "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOeQ0B2cVd0tZRmBAQEQJlFoTjf1EBm9PTSxGv7gNxQm x"' \
  >>"$mut/infra/ansible/group_vars/a8.yml"
assert_exit "мутація S3a: a8_ctl_local_pubkey у group_vars → 1" 1 "$mut" "a8_ctl_local_pubkey задано в group_vars"
cp "$REPO/infra/ansible/group_vars/a8.yml" "$mut/infra/ansible/group_vars/a8.yml"
printf '%s\n' 'a8_ctl_local_pubkey: ""' >>"$mut/infra/ansible/group_vars/a8.yml"
assert_exit "S3a: порожній a8_ctl_local_pubkey у group_vars — не друге джерело → 0" 0 "$mut"
cp "$REPO/infra/ansible/group_vars/a8.yml" "$mut/infra/ansible/group_vars/a8.yml"

# Інваріант 22 — запис і читання вмісту в теках agent ідуть від agent.
# mut22: рівно одне порушення, і в ньому — назва задачі (рецензія #364, п.7).
mut22() { # mut22 <назва> <файл> <було> <стало> <назва задачі в порушенні>
  python3 - "$mut/$2" "$3" "$4" <<'PY2'
import sys
p, old, new = sys.argv[1:4]
s = open(p).read()
assert s.count(old) == 1, "фікстура застаріла: " + old[:60]
open(p, "w").write(s.replace(old, new, 1))
PY2
  assert_exit "мутація 22: $1 → 1" 1 "$mut" "«$5»"
  cp "$REPO/$2" "$mut/$2"
}
AS_AGENT='  become: true
  become_user: "{{ a8_agent_user }}"'
mut22 "помічник довіри agent від root" "$TASKS_M" '  failed_when: a8_trust.rc not in [0, 3]
'"$AS_AGENT" '  failed_when: a8_trust.rc not in [0, 3]' "Mark the main clone as trusted"
mut22 "помічник довіри з become: false" "$TASKS_M" '  failed_when: a8_trust.rc not in [0, 3]
  become: true' '  failed_when: a8_trust.rc not in [0, 3]
  become: false' "Mark the main clone as trusted"
mut22 "помічник довіри — argv кількома рядками, від root" "$TASKS_M" '  ansible.builtin.command: "/usr/local/bin/a8-trust {{ a8_repo_dir }}"
  register: a8_trust
  changed_when: "'"'"'CHANGED'"'"' in a8_trust.stdout"
  failed_when: a8_trust.rc not in [0, 3]
'"$AS_AGENT" '  ansible.builtin.command:
    argv:
      - /usr/local/bin/a8-trust
      - "{{ a8_repo_dir }}"
  register: a8_trust
  changed_when: "'"'"'CHANGED'"'"' in a8_trust.stdout"
  failed_when: a8_trust.rc not in [0, 3]' "Mark the main clone as trusted"
mut22 "робочі теки agent від root" "$TASKS_M" '    follow: false
'"$AS_AGENT"'
  when: a8_as_agent | bool
  loop:' '    follow: false
  when: a8_as_agent | bool
  loop:' "Create agent working directories"
mut22 "робочі теки без follow: false" "$TASKS_M" '    mode: "0755"
    follow: false
'"$AS_AGENT" '    mode: "0755"
'"$AS_AGENT" "Create agent working directories"
mut22 ".gemini від root" "$TASKS_M" '    mode: "0700"
    follow: false
'"$AS_AGENT"'
  when: a8_as_agent | bool
' '    mode: "0700"
    follow: false
  when: a8_as_agent | bool
' "Create the mount point for the agy settings copy in the container home"
mut22 ".ssh для a8-ctl від root" "$TASKS_M" '    follow: false
'"$AS_AGENT"'
  when:
    - a8_ctl_pubkeys | length > 0' '    follow: false
  when:
    - a8_ctl_pubkeys | length > 0' "Ensure agent ssh directory exists for the a8-ctl key"
mut22 "відкликання рядків authorized_keys від root" "$TASKS_M" '    state: absent
'"$AS_AGENT" '    state: absent' "Revoke a8-ctl key lines that are not current"
mut22 "запис ключа a8-ctl від root" "$TASKS_M" '    mode: "0600"
'"$AS_AGENT"'
  when: a8_as_agent | bool
  loop: "{{ a8_ctl_pubkeys }}"' '    mode: "0600"
  when: a8_as_agent | bool
  loop: "{{ a8_ctl_pubkeys }}"' "Authorize the orchestrator key for a8-ctl only"
mut22 "known_hosts знову через copy від root" "$TASKS_M" '  ansible.builtin.command:
    argv: [/usr/bin/install, -T, -m, "0644", /dev/stdin, "{{ a8_agent_home }}/.ssh/known_hosts"]
    stdin: "{{ a8_known_hosts_text }}"
    stdin_add_newline: false
  changed_when: true
'"$AS_AGENT" '  ansible.builtin.copy:
    content: "{{ a8_known_hosts_text }}"
    dest: "{{ a8_agent_home }}/.ssh/known_hosts"
    mode: "0644"' "Write known_hosts for github.com as agent when it differs"
mut22 "id_push через copy від agent" "$TASKS_M" '  ansible.builtin.command:
    argv: [/usr/bin/install, -T, -m, "0600", /dev/stdin, "{{ a8_agent_home }}/.ssh/id_push"]
    stdin: "{{ a8_id_push_text }}"
    stdin_add_newline: false
  changed_when: true
  no_log: true
'"$AS_AGENT" '  ansible.builtin.copy:
    content: "{{ a8_id_push_text }}"
    dest: /srv/x
  no_log: true
'"$AS_AGENT" "Write the push deploy key as agent when it differs"
mut22 "V3a читає конфіг agent від root" "$VERIFY_Y" '  failed_when: false
'"$AS_AGENT"'

- name: V3b' '  failed_when: false

- name: V3b' "V3a — read Claude Code config"
mut16 "22: блок V26 без become_user — підзадачі від root" "$VERIFY_Y" '- name: V26 — agy container through the wrapper, with a throwaway settings copy
  become: true
  become_user: "{{ a8_agent_user }}"' '- name: V26 — agy container through the wrapper, with a throwaway settings copy
  become: true' "«V26c — fresh copy directory, as the tick makes it» — file у теці agent не від agent"
mut22 "у блоці agent підзадача з become_user: root" "$VERIFY_Y" '    - name: V26c — fresh copy directory, as the tick makes it
      ansible.builtin.file:' '    - name: V26c — fresh copy directory, as the tick makes it
      become_user: root
      ansible.builtin.file:' "V26c — fresh copy directory, as the tick makes it"
mut16 "22: authorized_key від root з a8_agent_home ~" "$TASKS_M" '- name: Look up the agent user' '- name: Lab authorized_key
  ansible.posix.authorized_key:
    user: agent
    key: x
    path: "{{ a8_agent_home ~ '"'"'/.ssh/authorized_keys'"'"' }}"

- name: Look up the agent user' "«Lab authorized_key» — authorized_key у теці agent не від agent"
# Синтетичні задачі перед «Look up the agent user» (контрприклади Neon #364, пп.1–7, 10–12).
add22() { # add22 <назва> <задача YAML> <очікувана назва задачі в порушенні або порожньо — 0>
  python3 - "$mut/$TASKS_M" "$2" <<'PY2'
import sys
p, task = sys.argv[1:3]
s = open(p).read()
a = "- name: Look up the agent user\n"
assert s.count(a) == 1
open(p, "w").write(s.replace(a, task.rstrip("\n") + "\n\n" + a, 1))
PY2
  if [[ -n "$3" ]]; then assert_exit "22: $1 → 1" 1 "$mut" "«$3»"; else assert_exit "22: $1 → 0" 0 "$mut"; fi
  cp "$REPO/$TASKS_M" "$mut/$TASKS_M"
}
for m in blockinfile replace ini_file get_url fetch assemble acl; do
  add22 "$m від root у теці agent" "- name: Lab $m
  ansible.builtin.$m:
    path: \"{{ a8_agent_home }}/x\"" "Lab $m"
done
# Від root: від agent template/unarchive дають ще й порушення «без ACL» (окремий сценарій нижче).
for m in template unarchive synchronize; do
  add22 "$m у теку agent" "- name: Lab $m
  ansible.builtin.$m:
    dest: \"{{ a8_agent_home }}/x\"" "Lab $m"
done
add22 "script від agent" '- name: Lab script
  ansible.builtin.script:
    cmd: x.sh
  become: true
  become_user: "{{ a8_agent_user }}"' "Lab script"
# Тут законно спрацьовують і інваріант 21 (помічник оркестратора), і 22 — перевіряємо 22.
python3 - "$mut/$TASKS_M" <<'PY2'
import sys
p = sys.argv[1]
s = open(p).read()
a = "- name: Look up the agent user\n"
assert s.count(a) == 1
open(p, "w").write(s.replace(a, '- name: Lab orch trust\n  ansible.builtin.command: "/usr/local/bin/a8-orch-trust {{ a8_repo_dir }}"\n\n' + a, 1))
PY2
assert_exit "22: a8-orch-trust від root у теці agent → 1" 1 "$mut"
grep -qF "«Lab orch trust» —  (помічник довіри) у теці agent" "$tmproot/out" || { echo "✗ 22: a8-orch-trust — немає порушення 22"; fail=1; }
cp "$REPO/$TASKS_M" "$mut/$TASKS_M"
add22 "authorized_key лише з user: agent" '- name: Lab ak user
  ansible.posix.authorized_key:
    user: "{{ a8_agent_user }}"
    key: x
    key_options: restrict,command="/usr/local/bin/a8-ctl"' "Lab ak user"
add22 "шлях через +" "- name: Lab plus
  ansible.builtin.file:
    path: \"{{ a8_agent_home + '/x' }}\"
    state: absent" "Lab plus"
add22 "шлях через path_join" "- name: Lab join
  ansible.builtin.file:
    path: \"{{ a8_agent_home | path_join('x') }}\"
    state: absent" "Lab join"
add22 "шлях ~agent/" '- name: Lab tilde
  ansible.builtin.file:
    path: ~agent/x
    state: absent' "Lab tilde"
add22 "шлях {{- a8_repo_dir }}" '- name: Lab dash
  ansible.builtin.file:
    path: "{{- a8_repo_dir }}/x"
    state: absent' "Lab dash"
add22 'become: "False" у лапках' '- name: Lab quoted false
  ansible.builtin.file:
    path: "{{ a8_repo_dir }}/x"
    state: absent
  become: "False"
  become_user: "{{ a8_agent_user }}"' "Lab quoted false"
add22 "вкладений block" '- name: Lab outer
  become: true
  become_user: "{{ a8_agent_user }}"
  block:
    - name: Lab inner
      become_user: root
      block:
        - name: Lab inner task
          ansible.builtin.debug:
            msg: x' "Lab inner"
add22 "у блоці agent підзадача з become: false" '- name: Lab block
  become: true
  become_user: "{{ a8_agent_user }}"
  block:
    - name: Lab child false
      ansible.builtin.file:
        path: "{{ a8_repo_dir }}/x"
        state: absent
      become: false' "Lab child false"
# Легітимні форми — без хибної відмови (п.10–11).
add22 "become_user в одинарних лапках і без пробілів" "- name: Lab quotes ok
  ansible.builtin.file:
    path: \"{{ a8_repo_dir }}/x\"
    state: absent
  become: true
  become_user: '{{a8_agent_user}}'" ""
add22 "include_tasks з file: — не модуль file" '- name: Lab include
  ansible.builtin.include_tasks:
    file: x.yml
  vars:
    d: "{{ a8_repo_dir }}"' ""
add22 "підзадача з become: true у блоці з become: false" '- name: Lab parent false
  become: false
  block:
    - name: Lab child true
      ansible.builtin.file:
        path: "{{ a8_repo_dir }}/x"
        state: absent
      become: true
      become_user: "{{ a8_agent_user }}"' ""
# Погляд безпеки #364: stat, find, command, ключі блоку після підзадач, PYTHONNOUSERSITE.
add22 "stat від root з контрольною сумою" '- name: Lab stat
  ansible.builtin.stat:
    path: "{{ a8_agent_home }}/.ssh/id_push"' "Lab stat"
add22 "stat від root з get_checksum: false — дозволено" '- name: Lab stat nosum
  ansible.builtin.stat:
    path: "{{ a8_agent_home }}/.ssh/id_push"
    get_checksum: false' ""
add22 "find від root" '- name: Lab find
  ansible.builtin.find:
    paths: "{{ a8_repo_dir }}"' "Lab find"
add22 "command від root зі шляхом agent" '- name: Lab cmd
  ansible.builtin.command:
    argv: [/usr/bin/install, -T, /dev/stdin, "{{ a8_agent_home }}/.ssh/x"]' "Lab cmd"
add22 "command від root з sudo -u агента (argv списком) — дозволено" '- name: Lab cmd sudo list
  ansible.builtin.command:
    argv:
      - sudo
      - -n
      - -u
      - "{{ a8_agent_user }}"
      - cat
      - "{{ a8_agent_home }}/.ssh/x"' ""
add22 "shell від root з sudo -u агента в рядку — дозволено" '- name: Lab shell sudo
  ansible.builtin.shell: sudo -n -u "{{ a8_agent_user }}" ls {{ a8_repo_dir }}' ""
add22 "задача від orchestrator у теці agent — дозволено (не root)" '- name: Lab orch
  ansible.builtin.command:
    argv: [ls, /home/agent/]
  become: true
  become_user: "{{ a8_orch_user }}"' ""
add22 "become_user блоку після підзадач" '- name: Lab late become
  block:
    - name: Lab late child
      ansible.builtin.debug:
        msg: x
  become: true
  become_user: "{{ a8_agent_user }}"' "Lab late become"
mut16 "22: play a8.yml без PYTHONNOUSERSITE" "infra/ansible/a8.yml" '  environment:
    PYTHONNOUSERSITE: "1"
' '' 'play без environment PYTHONNOUSERSITE'
# Рецензія Hydrogen на daa2810: raw, shell, runuser, argv поспіль, loop-словники, k=v.
add22 "raw від root зі шляхом agent" '- name: Lab raw
  ansible.builtin.raw: ls {{ a8_repo_dir }}' "Lab raw"
add22 "shell від root зі шляхом agent" '- name: Lab shell root
  ansible.builtin.shell: cat {{ a8_repo_dir }}/x' "Lab shell root"
add22 "shell: root-команда, а sudo -u агента лише далі" '- name: Lab shell late sudo
  ansible.builtin.shell: rm -f {{ a8_repo_dir }}/x && sudo -n -u "{{ a8_agent_user }}" true' "Lab shell late sudo"
add22 "shell: sudo -u агента, але далі && root-команда" '- name: Lab shell then root
  ansible.builtin.shell: sudo -n -u "{{ a8_agent_user }}" true && rm -f {{ a8_repo_dir }}/x' "Lab shell then root"
add22 "runuser з прапорцями перед -u — дозволено" '- name: Lab runuser
  ansible.builtin.command: runuser -m -u "{{ a8_agent_user }}" -- ls {{ a8_repo_dir }}' ""
add22 "argv: sudo не першим" '- name: Lab argv order
  ansible.builtin.command:
    argv:
      - cat
      - "{{ a8_repo_dir }}/x"
      - sudo
      - -u
      - "{{ a8_agent_user }}"' "Lab argv order"
add22 "argv рядком: sudo -n -u агента першим — дозволено" '- name: Lab argv flow
  ansible.builtin.command:
    argv: [sudo, -n, -u, "{{ a8_agent_user }}", cat, "{{ a8_repo_dir }}/x"]' ""
add22 "stat k=v з get_checksum=false — дозволено" '- name: Lab stat kv
  ansible.builtin.stat: path={{ a8_repo_dir }} get_checksum=false' ""
add22 "loop зі словниками з name:, become після loop — не блок" '- name: Lab loop dicts
  ansible.builtin.debug:
    msg: "{{ item.name }}"
  loop:
    - name: a
    - name: b
  become: true
  become_user: "{{ a8_agent_user }}"' ""
mut16 "22: PYTHONNOUSERSITE не в environment play" "infra/ansible/a8.yml" '  environment:
    PYTHONNOUSERSITE: "1"
' '  vars_extra:
    PYTHONNOUSERSITE: "1"
' 'play без environment PYTHONNOUSERSITE'
add22 "vars: перевизначає a8_repo_dir для іншої теки — не згадка теки agent" '- name: Lab vars override
  ansible.builtin.template:
    src: x.j2
    dest: /usr/local/bin/x
  vars:
    a8_agent_home: "{{ a8_orch_home }}"
    a8_repo_dir: "{{ a8_orch_repo_dir }}"' ""
add22 "vars: значення з теки agent — згадка" '- name: Lab vars agent value
  ansible.builtin.template:
    src: x.j2
    dest: "{{ d }}/x"
  vars:
    d: "{{ a8_repo_dir }}"' "Lab vars agent value"
# Хендлери ролі — теж перевіряються.
mkdir -p "$mut/infra/ansible/roles/a8/handlers"
cp "$mut/infra/ansible/roles/a8/handlers/main.yml" "$tmproot/handlers.bak" 2>/dev/null || : >"$tmproot/handlers.bak"
printf '%s\n' '- name: Lab handler' '  ansible.builtin.file:' '    path: "{{ a8_repo_dir }}/x"' '    state: absent' >>"$mut/infra/ansible/roles/a8/handlers/main.yml"
assert_exit "мутація 22: root-хендлер у теці agent → 1" 1 "$mut" "«Lab handler»"
cp "$tmproot/handlers.bak" "$mut/infra/ansible/roles/a8/handlers/main.yml"
mut22 "V26c без follow: false" "$VERIFY_Y" '        mode: "0700"
        follow: false
      loop: [absent, directory]' '        mode: "0700"
      loop: [absent, directory]' "V26c — fresh copy directory, as the tick makes it"
# Файл задач у підтеці — теж перевіряється.
mkdir -p "$mut/infra/ansible/roles/a8/tasks/sub"
printf '%s\n' '- name: Lab sub task' '  ansible.builtin.file:' '    path: /home/agent/x' '    state: absent' >"$mut/infra/ansible/roles/a8/tasks/sub/x.yaml"
assert_exit "мутація 22: файл задач у підтеці (*.yaml) → 1" 1 "$mut" "«Lab sub task»"
rm -rf "$mut/infra/ansible/roles/a8/tasks/sub"
# Коментар із a8-trust у root-задачі — не запуск помічника (strip_comments).
python3 - "$mut/$TASKS_M" <<'PY2'
import sys
p = sys.argv[1]
s = open(p).read()
a = "- name: Look up the agent user\n"
assert s.count(a) == 1
open(p, "w").write(s.replace(a, "- name: Lab note\n  # /usr/local/bin/a8-trust {{ a8_repo_dir }} — лише коментар\n  ansible.builtin.debug:\n    msg: x\n\n" + a, 1))
PY2
assert_exit "22: коментар із a8-trust у root-задачі — не порушення → 0" 0 "$mut"
cp "$REPO/$TASKS_M" "$mut/$TASKS_M"

# Інваріант 23 — умова з `x if y else z` без дужок (V27d, 15.12) ламає `{% if %}` Ansible.
# Два режими розбору: з модулем `yaml` (точний) і без нього (`python3 -S`, лише однорядкові умови).
python3 - "$mut/$VERIFY_Y" <<'PY23'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
a = "      - (item.stat.isdir if item.item.path in [a8_orch_home, a8_agent_home, a8_orch_ctl_dir, a8_orch_ctl_dir | dirname] else item.stat.isreg)\n"
assert s.count(a) == 1, "V27d з дужками не знайдено"
open(p, "w", encoding="utf-8").write(s.replace(a, "      - item.stat.isdir if item.item.path in [a8_orch_home, a8_agent_home, a8_orch_ctl_dir, a8_orch_ctl_dir | dirname] else item.stat.isreg\n"))
PY23
assert_exit "інваріант 23 (умови Jinja): V27d без обох дужок → 1" 1 "$mut" "з \`if\` поза дужками"
CHECK_A8_PYTHON="python3 -S" assert_exit "інваріант 23 (умови Jinja) без site-пакетів — однорядковий V27d ловить і так → 1" 1 "$mut" "з \`if\` поза дужками"
cp "$REPO/$VERIFY_Y" "$mut/$VERIFY_Y"
# Чисте дерево — нуль в обох режимах (CI 15.12: блокові скаляри й '' давали хибні спрацювання).
assert_exit "інваріант 23 (умови Jinja): чиста роль → 0" 0 "$mut"
CHECK_A8_PYTHON="python3 -S" assert_exit "інваріант 23 (умови Jinja) без site-пакетів: чиста роль → 0" 0 "$mut"
H23="$mut/infra/ansible/roles/a8/handlers/main.yml"
mkdir -p "$(dirname "$H23")"
cp "$H23" "$tmproot/handlers23.bak" 2>/dev/null || : >"$tmproot/handlers23.bak"
lab23() { # lab23 <назва> <очікуваний код без yaml> <очікуваний код з yaml> <рядки задачі…>
  local name="$1" plain="$2" withyaml="$3"
  shift 3
  cp "$tmproot/handlers23.bak" "$H23"
  printf '%s\n' "$@" >>"$H23"
  CHECK_A8_PYTHON="python3 -S" assert_exit "інваріант 23 без yaml: $name → $plain" "$plain" "$mut"
  if python3 -I -c 'import yaml' 2>/dev/null; then
    assert_exit "інваріант 23 з yaml: $name → $withyaml" "$withyaml" "$mut"
  else
    echo "⚠ інваріант 23 з yaml: $name — НЕ ПЕРЕВІРЕНО (немає модуля yaml)"
  fi
  cp "$tmproot/handlers23.bak" "$H23"
}
lab23 "when без дужок одним рядком" 1 1 '- name: Lab when' '  ansible.builtin.debug:' '    msg: x' '  when: a if b else c'
lab23 "if у дужках і в лапках" 0 0 '- name: Lab when ok' '  ansible.builtin.debug:' '    msg: x' "  when: (a if b else c) and 'if' in d"
lab23 "YAML-лапки '' усередині умови" 0 0 '- name: Lab quotes' '  ansible.builtin.debug:' '    msg: x' "  when: \"'x'' y' in z\""
lab23 "блоковий скаляр - >- з if без дужок (без yaml — пропуск, з yaml — ловить)" 0 1 '- name: Lab folded' '  ansible.builtin.assert:' '    that:' '      - >-' '        a if b' '        else c'
lab23 "інлайн-список [a if b else c] (без yaml — пропуск, з yaml — ловить)" 0 1 '- name: Lab inline' '  ansible.builtin.assert:' '    that: [a if b else c]'
lab23 "умова з «: » без лапок — словник, завжди істина (V30d, 24.12)" 0 1 '- name: Lab dict' '  ansible.builtin.assert:' '    that:' "      - a.stdout is search('x: y')"
lab23 "та сама умова в лапках" 0 0 '- name: Lab dict ok' '  ansible.builtin.assert:' '    that:' "      - \"a.stdout is search('x: y')\""
lab23 "when: усередині чужого msg: | — не умова" 0 0 '- name: Lab msg' '  ansible.builtin.debug:' '    msg: |' '      when: a if b else c'
lab23 "багаторядкова умова з дужками — не порушення" 0 0 '- name: Lab multi' '  ansible.builtin.assert:' '    that:' '      - >-' '        (a if b' '        else c)'
if python3 -I -c 'import yaml, jinja2' 2>/dev/null; then
  cp "$tmproot/handlers23.bak" "$H23"
  printf '%s\n' '- name: Lab jinja' '  ansible.builtin.debug:' '    msg: x' '  when: a ==' >>"$H23"
  assert_exit "інваріант 23 з jinja2: умова, яку не розбирає Jinja (без if) → 1" 1 "$mut" "не розбирається Jinja"
  cp "$tmproot/handlers23.bak" "$H23"
else
  echo "⚠ інваріант 23 з jinja2 — НЕ ПЕРЕВІРЕНО (немає модуля yaml чи jinja2)"
fi

# Інваріант 24 — двері з libexec без змінних play (V29g на A8, 17.12): a8.yml дає всім
# задачам PYTHONNOUSERSITE=1, двері з #377 на нього відмовляють. До 17.12 V29f падала,
# а V29f5–f6 проходили відмовою середовища.
cp "$REPO/$VERIFY_Y" "$mut/$VERIFY_Y"
assert_exit "інваріант 24: чиста роль → 0" 0 "$mut"
mut24() { # mut24 <назва> <було> <стало> <фрагмент повідомлення>
  python3 - "$mut/$VERIFY_Y" "$2" "$3" <<'PY24'
import sys
p, a, b = sys.argv[1:4]
s = open(p, encoding="utf-8").read()
assert s.count(a) == 1, a
open(p, "w", encoding="utf-8").write(s.replace(a, b))
PY24
  assert_exit "мутація 24 (двері): $1 → 1" 1 "$mut" "$4"
  cp "$REPO/$VERIFY_Y" "$mut/$VERIFY_Y"
}
mut24 "V29f5 напряму, як на main до 17.12" "argv: [/usr/bin/env, -u, PYTHONNOUSERSITE, /usr/local/libexec/a8-orch/orch-gh.sh]" "argv: [/usr/local/libexec/a8-orch/orch-gh.sh]" "зі змінними play"
mut24 "V29f6: env без -u" "argv: [/usr/bin/env, -u, PYTHONNOUSERSITE, /usr/local/libexec/a8-orch/orch-step-gh.sh]" "argv: [/usr/bin/env, /usr/local/libexec/a8-orch/orch-step-gh.sh]" "без -u PYTHONNOUSERSITE"
mut24 "V29f6: -u іншої змінної" "argv: [/usr/bin/env, -u, PYTHONNOUSERSITE, /usr/local/libexec/a8-orch/orch-step-gh.sh]" "argv: [/usr/bin/env, -u, LANG, /usr/local/libexec/a8-orch/orch-step-gh.sh]" "без -u PYTHONNOUSERSITE"
mut24 "V29f: блоковий argv напряму" "    argv: [/usr/bin/env, -u, PYTHONNOUSERSITE, /usr/local/libexec/a8-orch/orch-queue.sh, status]" "    argv:
      - /usr/local/libexec/a8-orch/orch-queue.sh
      - status" "зі змінними play"
mut24 "V29f: cmd напряму" "    argv: [/usr/bin/env, -u, PYTHONNOUSERSITE, /usr/local/libexec/a8-orch/orch-queue.sh, status]" "    cmd: /usr/local/libexec/a8-orch/orch-queue.sh status" "зі змінними play"
mut24 "V29g не відрізняє відмову середовища у f6" "      - \"'середовище з' not in a8_v_step_door.stderr\"
" "" "не відрізняє відмову середовища"
mut24 "проба брудного середовища без assert" "      - \"'середовище з' in a8_v_dirty_door.stderr\"
" "" "без assert 'середовище з'"
python3 - "$mut/$VERIFY_Y" <<'PY24C'
import re, sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
t, n = re.subn(r"- name: V29f7 .*?(?=- name: V29f4 )", "", s, count=1, flags=re.S)
assert n == 1
open(p, "w", encoding="utf-8").write(t)
PY24C
assert_exit "мутація 24 (двері): проби брудного середовища немає → 1" 1 "$mut" "проби «dirty environment» немає"
cp "$REPO/$VERIFY_Y" "$mut/$VERIFY_Y"
python3 - "$mut/$VERIFY_Y" <<'PY24B'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
a = "    argv: [/usr/bin/env, -u, PYTHONNOUSERSITE, /usr/local/libexec/a8-orch/orch-queue.sh, status]\n"
assert s.count(a) == 1
open(p, "w", encoding="utf-8").write(s.replace(a, "    argv:\n      - /usr/bin/env\n      - -u\n      - PYTHONNOUSERSITE\n      - /usr/local/libexec/a8-orch/orch-queue.sh\n      - status\n"))
PY24B
assert_exit "інваріант 24: блоковий argv з env -u — не порушення → 0" 0 "$mut"
cp "$REPO/$VERIFY_Y" "$mut/$VERIFY_Y"
# `[` з наступного рядка — так flow-список переносить prettier.
mut24 "V29f3: flow-список з наступного рядка напряму" "    argv:
      - /usr/bin/env
      - -u
      - PYTHONNOUSERSITE
      - /usr/local/libexec/a8-orch/orch-outbox-read.py
      - \"{{ item }}\"" "    argv:
      [
        /usr/local/libexec/a8-orch/orch-outbox-read.py,
        \"{{ item }}\",
      ]" "зі змінними play"

# Рецензія #391 (Hydrogen, Neon, Sonnet; 17.12): форми, які інваріант 24 пропускав.
mut24 "V29f5 не відрізняє відмову середовища" "      - \"'середовище з' not in a8_v_gh_door.stderr\"
" "" "не відрізняє відмову середовища"
mut24 "V29f: вільна форма command напряму" "  ansible.builtin.command:
    argv: [/usr/bin/env, -u, PYTHONNOUSERSITE, /usr/local/libexec/a8-orch/orch-queue.sh, status]
    chdir: /
" "  ansible.builtin.command: /usr/local/libexec/a8-orch/orch-queue.sh status
  args:
    chdir: /
" "зі змінними play"
mut24 "V29f: shell з cd попереду" "  ansible.builtin.command:
    argv: [/usr/bin/env, -u, PYTHONNOUSERSITE, /usr/local/libexec/a8-orch/orch-queue.sh, status]
" "  ansible.builtin.shell: cd / && /usr/local/libexec/a8-orch/orch-queue.sh status
  args:
" "зі змінними play"
mut24 "V29f: shell | — двері другим рядком" "  ansible.builtin.command:
    argv: [/usr/bin/env, -u, PYTHONNOUSERSITE, /usr/local/libexec/a8-orch/orch-queue.sh, status]
    chdir: /
" "  ansible.builtin.shell: |
    cd /
    /usr/local/libexec/a8-orch/orch-queue.sh status
" "зі змінними play"
mut24 "V29f: command >- на кількох рядках" "  ansible.builtin.command:
    argv: [/usr/bin/env, -u, PYTHONNOUSERSITE, /usr/local/libexec/a8-orch/orch-queue.sh, status]
    chdir: /
" "  ansible.builtin.command: >-
    /usr/local/libexec/a8-orch/orch-queue.sh
    status
" "зі змінними play"
mut24 "V29f: -u після дверей (аргумент дверей, не env)" "argv: [/usr/bin/env, -u, PYTHONNOUSERSITE, /usr/local/libexec/a8-orch/orch-queue.sh, status]" "argv: [/usr/bin/env, /usr/local/libexec/a8-orch/orch-queue.sh, -u, PYTHONNOUSERSITE, status]" "без -u PYTHONNOUSERSITE"
mut24 "V29f5: env без шляху і без -u" "argv: [/usr/bin/env, -u, PYTHONNOUSERSITE, /usr/local/libexec/a8-orch/orch-gh.sh]" "argv: [env, /usr/local/libexec/a8-orch/orch-gh.sh]" "без -u PYTHONNOUSERSITE"
mut24 "V29f: argv: [ з елементами на наступних рядках" "    argv: [/usr/bin/env, -u, PYTHONNOUSERSITE, /usr/local/libexec/a8-orch/orch-queue.sh, status]" "    argv: [/usr/local/libexec/a8-orch/orch-queue.sh,
      status]" "зі змінними play"
mut24 "V29f3: порожній рядок у блоковому argv" "      - /usr/bin/env
      - -u
      - PYTHONNOUSERSITE
      - /usr/local/libexec/a8-orch/orch-outbox-read.py" "      - /usr/bin/env

      - /usr/local/libexec/a8-orch/orch-outbox-read.py" "без -u PYTHONNOUSERSITE"
mut24 "проба брудного середовища без rc == 126" "      - a8_v_dirty_door.rc == 126
" "" "без assert a8_v_dirty_door.rc == 126"
mut24 "assert брудного середовища лише в коментарі" "      - \"'середовище з' in a8_v_dirty_door.stderr\"
" "      # - \"'середовище з' in a8_v_dirty_door.stderr\"
" "без assert 'середовище з'"
mut24 "assert брудного середовища лише в fail_msg" "      - \"'середовище з' in a8_v_dirty_door.stderr\"
    fail_msg: >-
" "    fail_msg: >-
      'середовище з' in a8_v_dirty_door.stderr
" "без assert 'середовище з'"

# Поза verify.yml: main.yml, handlers і підтека tasks/.
DOOR_TASK='
- name: Lab door
  ansible.builtin.command:
    argv: [/usr/local/libexec/a8-orch/orch-queue.sh, status]
  changed_when: false
'
printf '%s' "$DOOR_TASK" >>"$mut/$TASKS_MAIN"
assert_exit "мутація 24 (двері): main.yml кличе двері напряму → 1" 1 "$mut" "tasks/main.yml"
cp "$REPO/$TASKS_MAIN" "$mut/$TASKS_MAIN"
printf '%s' "${DOOR_TASK/Lab door/Lab door in a dirty environment}" >>"$mut/$TASKS_MAIN"
assert_exit "мутація 24 (двері): «dirty environment» поза verify.yml → 1" 1 "$mut" "поза verify.yml"
cp "$REPO/$TASKS_MAIN" "$mut/$TASKS_MAIN"
printf '%s' "$DOOR_TASK" >>"$H23"
assert_exit "мутація 24 (двері): хендлер кличе двері напряму → 1" 1 "$mut" "handlers/main.yml"
cp "$REPO/infra/ansible/roles/a8/handlers/main.yml" "$H23"
mkdir -p "$mut/infra/ansible/roles/a8/tasks/lab24"
printf -- '---%s' "$DOOR_TASK" >"$mut/infra/ansible/roles/a8/tasks/lab24/door.yaml"
assert_exit "мутація 24 (двері): підтека tasks/, *.yaml → 1" 1 "$mut" "lab24/door.yaml"
rm -r "$mut/infra/ansible/roles/a8/tasks/lab24"

# Позитивні: чисті форми, яких до рецензії не було в тестах.
python3 - "$mut/$VERIFY_Y" <<'PY24D'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
a = """    argv:
      - /usr/bin/env
      - -u
      - PYTHONNOUSERSITE
      - /usr/local/libexec/a8-orch/orch-outbox-read.py
      - "{{ item }}"
"""
b = """    argv:
      [
        /usr/bin/env,
        -u,
        PYTHONNOUSERSITE,
        /usr/local/libexec/a8-orch/orch-outbox-read.py,
        "{{ item }}",
      ]
"""
assert s.count(a) == 1
s = s.replace(a, b)
a = "  ansible.builtin.command:\n    argv: [/usr/bin/env, -u, PYTHONNOUSERSITE, /usr/local/libexec/a8-orch/orch-queue.sh, status]\n"
b = "  ansible.builtin.shell: cd / && env -u PYTHONNOUSERSITE /usr/local/libexec/a8-orch/orch-queue.sh status\n  args:\n"
assert s.count(a) == 1
s = s.replace(a, b)
open(p, "w", encoding="utf-8").write(s)
PY24D
assert_exit "інваріант 24: flow-список з наступного рядка і shell з cd, обидва з env -u → 0" 0 "$mut"
cp "$REPO/$VERIFY_Y" "$mut/$VERIFY_Y"

# Інваріант 25 — ufw-обв'язку docker ставить роль, і безпечно (#117, 17.12): до цього
# drop-in ufw-reload.conf і блок DOCKER-USER в after.rules стояли на A8 лише руками.
cp "$REPO/$TASKS_M" "$mut/$TASKS_M"
assert_exit "інваріант 25 (ufw): чиста роль → 0" 0 "$mut"
mut25() { # mut25 <назва> <файл> <було> <стало> <фрагмент порушення>
  python3 - "$mut/$2" "$3" "$4" <<'PY25'
import sys
p, old, new = sys.argv[1:4]
s = open(p, encoding="utf-8").read()
assert s.count(old) == 1, "фікстура застаріла: " + old[:60]
open(p, "w", encoding="utf-8").write(s.replace(old, new, 1))
PY25
  assert_exit "мутація 25 (ufw): $1 → 1" 1 "$mut" "$5"
  cp "$REPO/$2" "$mut/$2"
}
mut25 "drop-in не ставиться" "$TASKS_M" "    dest: /etc/systemd/system/docker.service.d/ufw-reload.conf" "    dest: /etc/systemd/system/docker.service.d/ufw-reload.conf.off" "роль не ставить"
mut25 "egress-drop-in сортується раніше за ufw-reload" "$TASKS_M" "    dest: /etc/systemd/system/docker.service.d/zz-a8-egress.conf
    owner: root" "    dest: /etc/systemd/system/docker.service.d/a8-egress.conf
    owner: root" "сортується раніше"
mut25 "blockinfile не на after.rules" "$TASKS_M" "    path: /etc/ufw/after.rules" "    path: /etc/ufw/before.rules" "немає blockinfile"
mut25 "інший маркер" "$TASKS_M" '    marker: "# {mark} A8 DOCKER-USER"' '    marker: "# {mark} DOCKER-USER"' "без маркера"
mut25 "без :DOCKER-USER - [0:0]" "$TASKS_M" "      :DOCKER-USER - [0:0]
" "" "не оголошує"
mut25 "create: true" "$TASKS_M" "    create: false
    backup: true" "    create: true
    backup: true" "без create: false"
mut25 "без backup" "$TASKS_M" "    create: false
    backup: true" "    create: false" "без backup: true"
mut25 "задача ufw reload" "$TASKS_M" "  notify: Reload systemd

- name: Declare the DOCKER-USER chain in ufw after.rules" "  notify: Reload systemd

- name: Lab reload
  ansible.builtin.command: ufw reload
  changed_when: true

- name: Declare the DOCKER-USER chain in ufw after.rules" "роль кличе ufw"
mut25 "модуль ufw" "$TASKS_M" "  notify: Reload systemd

- name: Declare the DOCKER-USER chain in ufw after.rules" "  notify: Reload systemd

- name: Lab module
  community.general.ufw:
    state: reloaded

- name: Declare the DOCKER-USER chain in ufw after.rules" "роль кличе ufw"
cp "$REPO/infra/ansible/roles/a8/files/ufw-reload.conf" "$tmproot/ufw-reload.bak"
sed -i '/^ExecStartPost=/d' "$mut/infra/ansible/roles/a8/files/ufw-reload.conf"
assert_exit "мутація 25 (ufw): drop-in без ExecStartPost ufw reload → 1" 1 "$mut" "немає ExecStartPost"
cp "$tmproot/ufw-reload.bak" "$mut/infra/ansible/roles/a8/files/ufw-reload.conf"
# Назва задачі з «ufw reload» — не виклик ufw.
assert_exit "інваріант 25 (ufw): «ufw reload» лише в name — не порушення → 0" 0 "$mut"
# Рецензії #392: DROP — захист, заради якого блок існує; RETURN — перед ним; інтерфейс — з машини.
mut25 "блок без DROP" "$TASKS_M" "      -A DOCKER-USER -i {{ a8_lan_iface }} -j DROP
" "" "ніщо не ріже"
mut25 "DROP з вшитим інтерфейсом замість a8_lan_iface" "$TASKS_M" "      -A DOCKER-USER -i {{ a8_lan_iface }} -j DROP" "      -A DOCKER-USER -i eth0 -j DROP" "ніщо не ріже"
mut25 "RETURN для RELATED,ESTABLISHED після DROP" "$TASKS_M" "      -A DOCKER-USER -m conntrack --ctstate RELATED,ESTABLISHED -j RETURN
      -A DOCKER-USER -i {{ a8_lan_iface }} -j DROP" "      -A DOCKER-USER -i {{ a8_lan_iface }} -j DROP
      -A DOCKER-USER -m conntrack --ctstate RELATED,ESTABLISHED -j RETURN" "без RETURN для RELATED,ESTABLISHED перед DROP"
mut25 "без assert інтерфейсу" "$TASKS_M" "      - a8_lan_iface in ansible_facts['interfaces']
" "" "немає assert, що a8_lan_iface"
H25="$mut/infra/ansible/roles/a8/handlers/main.yml"
cp "$H25" "$tmproot/handlers25.bak"
printf '%s\n' '' '- name: Lab ufw handler' '  ansible.builtin.command: ufw reload' '  changed_when: true' >>"$H25"
assert_exit "мутація 25 (ufw): ufw reload у handlers/main.yml → 1" 1 "$mut" "роль кличе ufw"
cp "$tmproot/handlers25.bak" "$H25"
mv "$mut/infra/ansible/roles/a8/files/ufw-reload.conf" "$tmproot/ufw-reload.moved"
assert_exit "мутація 25 (ufw): files/ufw-reload.conf видалено → 1" 1 "$mut" "немає ExecStartPost"
mv "$tmproot/ufw-reload.moved" "$mut/infra/ansible/roles/a8/files/ufw-reload.conf"
assert_exit "інваріант 25 (ufw): після мутацій роль знову чиста → 0" 0 "$mut"

# Дельта-рецензія #391 (Hydrogen п. 1, Sonnet 7a; 18.12).
mut24 "V29f5: однорядковий argv з ] усередині елемента" "argv: [/usr/bin/env, -u, PYTHONNOUSERSITE, /usr/local/libexec/a8-orch/orch-gh.sh]" "argv: [/usr/bin/env, \"{{ a8_x[0] }}\", /usr/local/libexec/a8-orch/orch-gh.sh]" "без -u PYTHONNOUSERSITE"
mut24 "V29f3: flow-список, перший рядок — коментар" "    argv:
      - /usr/bin/env
      - -u
      - PYTHONNOUSERSITE
      - /usr/local/libexec/a8-orch/orch-outbox-read.py
      - \"{{ item }}\"" "    argv:
      [
        # двері напряму
        /usr/local/libexec/a8-orch/orch-outbox-read.py,
        \"{{ item }}\",
      ]" "зі змінними play"
mut24 "V29f: argv: [ з коментарем після дужки" "    argv: [/usr/bin/env, -u, PYTHONNOUSERSITE, /usr/local/libexec/a8-orch/orch-queue.sh, status]" "    argv: [ # двері напряму
      /usr/local/libexec/a8-orch/orch-queue.sh, status]" "зі змінними play"
python3 - "$mut/$VERIFY_Y" <<'PY24E'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
a = "    argv: [/usr/bin/env, -u, PYTHONNOUSERSITE, /usr/local/libexec/a8-orch/orch-queue.sh, status]\n"
b = "    argv: [/usr/bin/env, -u,\n\n\n      PYTHONNOUSERSITE, /usr/local/libexec/a8-orch/orch-queue.sh, status]\n"
assert s.count(a) == 1
open(p, "w", encoding="utf-8").write(s.replace(a, b))
PY24E
assert_exit "інваріант 24: порожні рядки посеред flow-списку не рвуть пару -u PYTHONNOUSERSITE → 0" 0 "$mut"
cp "$REPO/$VERIFY_Y" "$mut/$VERIFY_Y"

# Мутації 26 (egress) — змінений скрипт egress оновлює набір одразу (V26g після #399, 21.12).
M26F="$mut/infra/ansible/roles/a8/tasks/main.yml"
mut26() { # mut26 <назва> <було> <стало> <очікуване порушення>
  python3 - "$M26F" "$2" "$3" <<'PY26'
import sys
p, a, b = sys.argv[1:4]
s = open(p, encoding="utf-8").read()
assert s.count(a) == 1, "фікстура застаріла: " + a[:60]
open(p, "w", encoding="utf-8").write(s.replace(a, b))
PY26
  assert_exit "мутація 26 (egress): $1 → 1" 1 "$mut" "$4"
  cp "$REPO/infra/ansible/roles/a8/tasks/main.yml" "$M26F"
}
mut26 "встановлення скрипта без register" "  register: a8_egress_refresh_script
" "" "a8-egress-refresh.sh.j2 без register"
mut26 "запускається таймер, а не сервіс оновлення" "    name: a8-egress-refresh.service
    state: restarted
" "    name: a8-egress-refresh.timer
    state: restarted
" "немає задачі, що запускає a8-egress-refresh.service"
mut26 "умова запуску не про змінений скрипт" "    - a8_egress_refresh_script is changed
" "    - a8_egress_enabled | bool
" "немає задачі, що запускає a8-egress-refresh.service"
mut26 "запуск лише enabled, без restarted" "    name: a8-egress-refresh.service
    state: restarted
" "    name: a8-egress-refresh.service
    enabled: true
" "немає задачі, що запускає a8-egress-refresh.service"
# mut26m <назва> <очікуваний exit> <очікуване порушення або ""> <було> <стало> [<було> <стало> …]
mut26m() {
  local name="$1" want="$2" msg="$3"; shift 3
  python3 - "$M26F" "$@" <<'PY26M'
import sys
p, pairs = sys.argv[1], sys.argv[2:]
s = open(p, encoding="utf-8").read()
it = iter(pairs)
for a, b in zip(it, it):
    assert s.count(a) == 1, "фікстура застаріла: " + a[:60]
    s = s.replace(a, b)
open(p, "w", encoding="utf-8").write(s)
PY26M
  assert_exit "мутація 26 (egress): $name → $want" "$want" "$mut" "$msg"
  cp "$REPO/infra/ansible/roles/a8/tasks/main.yml" "$M26F"
}
# Neon №3: юніт сервісу лише в назві задачі, а модуль запускає таймер.
mut26m "сервіс лише в назві задачі, модуль — таймер" 1 "немає задачі, що запускає a8-egress-refresh.service" \
  "- name: Refresh the egress set now when its script changed
" "- name: Refresh via a8-egress-refresh.service timer
" "    name: a8-egress-refresh.service
    state: restarted
" "    name: a8-egress-refresh.timer
    state: restarted
"
# Neon №4: лапки навколо значень — не вимикають інваріант і не дають хибного падіння.
mut26m "лапки в src/name/state — чиста роль" 0 "" \
  "    src: a8-egress-refresh.sh.j2
" "    src: 'a8-egress-refresh.sh.j2'
" "    name: a8-egress-refresh.service
    state: restarted
" "    name: \"a8-egress-refresh.service\"
    state: 'restarted'
" "    src: a8-egress-rules.sh.j2
" "    src: 'a8-egress-rules.sh.j2'
"
# Порядок: оновлення набору знову до встановлення a8-egress-rules (рецензія Hydrogen, #400).
python3 - "$M26F" <<'PY26O'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
r = "- name: Install egress enforcement script\n"
f = "- name: Refresh the egress set now when its script changed\n"
a = "- name: Apply egress enforcement rules\n"
assert s.count(r) == 1 and s.count(f) == 1 and s.count(a) == 1, "фікстура застаріла: задачі egress виглядають інакше"
i, j, k = s.index(r), s.index(f), s.index(a)
assert i < j < k, "фікстура застаріла: порядок задач egress інший"
open(p, "w", encoding="utf-8").write(s[:i] + s[j:k] + s[i:j] + s[k:])
PY26O
assert_exit "мутація 26 (egress): оновлення набору до встановлення a8-egress-rules → 1" 1 "$mut" "запускається до встановлення a8-egress-rules"
cp "$REPO/infra/ansible/roles/a8/tasks/main.yml" "$M26F"
# Те саме з одинарними лапками в src: правил — порядок однаково перевіряється (Neon №4).
python3 - "$M26F" <<'PY26Q'
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
r = "- name: Install egress enforcement script\n"
f = "- name: Refresh the egress set now when its script changed\n"
a = "- name: Apply egress enforcement rules\n"
q = "    src: a8-egress-rules.sh.j2\n"
assert s.count(q) == 1, "фікстура застаріла: src правил виглядає інакше"
s = s.replace(q, "    src: 'a8-egress-rules.sh.j2'\n")
i, j, k = s.index(r), s.index(f), s.index(a)
open(p, "w", encoding="utf-8").write(s[:i] + s[j:k] + s[i:j] + s[k:])
PY26Q
assert_exit "мутація 26 (egress): порядок хибний, src правил в одинарних лапках → 1" 1 "$mut" "запускається до встановлення a8-egress-rules"
cp "$REPO/infra/ansible/roles/a8/tasks/main.yml" "$M26F"
assert_exit "інваріант 26 (egress): після мутацій роль знову чиста → 0" 0 "$mut"

if [[ "$fail" -eq 0 ]]; then
  echo "check-ansible-a8: усі перевірки пройдено"
else
  echo "check-ansible-a8: є падіння" >&2
fi
exit "$fail"
