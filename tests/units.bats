#!/usr/bin/env bats
#
# Functions called on their own: the limits of the lists, the values right
# at a boundary, what a guard refuses. Each of these conditions could be
# broken without any other test failing.
#
# "call" runs a script after sourcing praetorian; the functions it defines
# replace praetorian's (or a command), so each test only reaches the
# condition it is about. The scripts are single-quoted on purpose, and "~"
# is the text praetorian prints, not a path (SC2088).
#
# shellcheck disable=SC2016,SC2030,SC2031,SC2088

setup() {
    export HOME="${BATS_TEST_TMPDIR}/home"
    mkdir -p "${HOME}"
    export PATH="${BATS_TEST_DIRNAME}/stubs:${PATH}"
    export BREW_CALLS="${BATS_TEST_TMPDIR}/brew_calls"
    export PORT_CALLS="${BATS_TEST_TMPDIR}/port_calls"
    export SUDO_CALLS="${BATS_TEST_TMPDIR}/sudo_calls"
    export OSASCRIPT_CALLS="${BATS_TEST_TMPDIR}/osascript_calls"
    : >"${BREW_CALLS}"
    : >"${PORT_CALLS}"
    : >"${SUDO_CALLS}"
    export PRAETORIAN_PORT_PREFIX="${BATS_TEST_TMPDIR}/opt"
    export T="${BATS_TEST_TMPDIR}"
    PRAETORIAN="${BATS_TEST_DIRNAME}/../praetorian"
}

# call '<script>' [arguments]
call() {
    local script=$1
    shift
    bash -c 'source "$1"; mkdir -p "${LOG_DIR}"
        # rows <n> <text>: "<text>1" … "<text>n", one per line.
        rows() { local i; for ((i = 1; i <= $1; i++)); do echo "$2${i}"; done; }
        script=$2; shift 2; eval "${script}"' _ "${PRAETORIAN}" "${script}" "$@"
}

# --- Lists cut at a limit: nothing lost without a word, no "0 more" ---------------

@test "say_names: 15 names all shown, the 16th counted, none → nothing" {
    run call 'say_names "$(rows 15 n)"'
    [[ "${output}" == *"n1, n2,"*"n15" ]] || false
    [[ "${output}" != *"more"* ]] || false
    run call 'say_names "$(rows 16 n)"'
    [[ "${output}" == *"n15 … (1 more, see the log)"* ]] || false
    [[ "${output}" != *"n16"* ]] || false
    run call 'rm -f "${LOG_DIR}"/*; say_names ""; ls "${LOG_DIR}"'
    [ "${output}" = "" ]
}

@test "sbom_diff_list: 15 changes all shown, the 16th counted, none → nothing" {
    local script='SBOM_TMP="${T}"; rows "$1" "$(printf "added\tpkg")" >"${T}/diff.tsv"; sbom_diff_list added'
    run call "${script}" 15
    [[ "${output}" == *"added (15):"*"- pkg15" ]] || false
    [[ "${output}" != *"more"* ]] || false
    run call "${script}" 16
    [[ "${output}" == *"- pkg15"*"… 1 more, see the log"* ]] || false
    [[ "${output}" != *"- pkg16"* ]] || false
    run call "${script}" 0
    [ "${output}" = "" ]
}

@test "sbom_trivy: 15 vulnerabilities all shown, the 16th counted" {
    # The fake python prints what the real one takes from trivy's report.
    printf '#!/usr/bin/env bash\ncat >/dev/null\nprintf "count\\t%%s\\t0\\n" "${VULNS}"\nfor ((i = 1; i <= VULNS; i++)); do printf "HIGH\\tpkg%%s\\n" "${i}"; done\n' >"${T}/py"
    chmod +x "${T}/py"
    local script='SBOM_TMP="${T}"; trivy() { echo "{}" >"${T}/trivy.json"; }; sbom_trivy "${T}/py" "${T}/out.json"'
    VULNS=15 run call "${script}"
    [[ "${output}" == *"15 HIGH / CRITICAL"*"- HIGH pkg15"* ]] || false
    [[ "${output}" != *"more, see the log"* ]] || false
    VULNS=16 run call "${script}"
    [[ "${output}" == *"- HIGH pkg15"*"… 1 more, see the log"* ]] || false
    [[ "${output}" != *"- HIGH pkg16"* ]] || false
}

@test "summary: 12 problems all shown, the 13th counted" {
    local script='while IFS= read -r p; do PROBLEMS+=("${p}"); done < <(rows "$1" "problem "); summary || true'
    run call "${script}" 12
    [[ "${output}" == *"- problem 12"* ]] || false
    [[ "${output}" != *"more, see the log"* ]] || false
    run call "${script}" 13
    [[ "${output}" == *"- problem 12"*"… 1 more, see the log"* ]] || false
    [[ "${output}" != *"- problem 13"* ]] || false
}

@test "settings before and after a migration: 10 all shown, the 11th counted" {
    local script='f=foo short=foo; brew() { echo /p; }; settings_scan() { :; }; settings_macports_path() { :; }
        settings_refs() { rows "${N}" "$(printf "file:1\t/p/bin/foo")"; }; '
    N=10 run call "export N; ${script} migrate_check_settings"
    [[ "${output}" == *"10 setting(s)"*"/p/bin/foo10"* ]] || false
    [[ "${output}" != *"more, see the log"* ]] || false
    N=11 run call "export N; ${script} migrate_check_settings"
    [[ "${output}" == *"/p/bin/foo10"*"… 1 more, see the log"* ]] || false
    [[ "${output}" != *"/p/bin/foo11"* ]] || false
    N=10 run call "export N; ${script} MIGRATE_SETTINGS=\$(settings_refs); migrate_settings_reminder"
    [[ "${output}" == *"10 setting(s) still name"*"/p/bin/foo10"* ]] || false
    [[ "${output}" != *"more, see the log"* ]] || false
    N=11 run call "export N; ${script} MIGRATE_SETTINGS=\$(settings_refs); migrate_settings_reminder; echo \"todo=\${#SETTINGS_TODO[@]}\""
    [[ "${output}" == *"/p/bin/foo10"*"… 1 more, see the log"*"todo=11"* ]] || false
    [[ "${output}" != *"/p/bin/foo11"* ]] || false
}

@test "migrate_batch_summary: 15 settings to change all shown, the 16th counted" {
    local script='while IFS= read -r p; do SETTINGS_TODO+=("${p}"); done < <(rows "$1" "setting "); migrate_batch_summary'
    run call "${script}" 15
    [[ "${output}" == *"15 setting(s) to change"*"- setting 15" ]] || false
    run call "${script}" 16
    [[ "${output}" == *"- setting 15"*"… 1 more, see the log" ]] || false
    [[ "${output}" != *"- setting 16"* ]] || false
    run call "${script}" 0
    [[ "${output}" != *"to change"* ]] || false
}

@test "migration_settings_note: 3 files named, the 4th counted, none → nothing" {
    local script='settings_refs() { local i; for ((i = 1; i <= N; i++)); do printf "f%s:1\tx\n" "${i}"; done; }; migration_settings_note foo'
    N=3 run call "export N; ${script}"
    [ "${output}" = " (settings name it: f1, f2, f3)" ]
    N=4 run call "export N; ${script}"
    [ "${output}" = " (settings name it: f1, f2, f3, … (1 more))" ]
    N=0 run call "export N; ${script}"
    [ "${output}" = "" ]
}

@test "doctor: 10 dead settings or files not yours all shown, the 11th counted" {
    local settings='settings_scan() { :; }; settings_macports_path() { :; }
        SETTINGS_HITS=$(rows "$1" "$(printf "foo\tfile:1\t/p/opt/foo")"); doctor_settings /p'
    run call "${settings}" 10
    [[ "${output}" == *"10 setting(s)"*"/p/opt/foo10"* ]] || false
    [[ "${output}" != *"more, see the log"* ]] || false
    run call "${settings}" 11
    [[ "${output}" == *"/p/opt/foo10"*"… 1 more, see the log"* ]] || false
    [[ "${output}" != *"/p/opt/foo11"* ]] || false
    local files='doctor_not_yours() { rows "${N}" /p/f | tr "\n" "\0"; }; N=$1; doctor_brew_ownership /p'
    run call "${files}" 9
    [[ "${output}" == *"9 path(s) in /p"* ]] || false
    [[ "${output}" != *"more, see the log"* ]] || false
    run call "${files}" 11
    [[ "${output}" == *"11 path(s) in /p"*"… 1 more, see the log"* ]] || false
}

@test "port_candidates: 6 versions of a port all listed, a 7th cuts the list and says so" {
    run call 'port_candidates lua "$(rows 6 lua)"'
    [ "${output}" = "lua1, lua2, lua3, lua4, lua5, lua6" ]
    run call 'port_candidates lua "$(rows 7 lua)"'
    [ "${output}" = "…, lua2, lua3, lua4, lua5, lua6, lua7 (7 versions: port echo 'lua*')" ]
}

@test "port_binary_sibling: at most 4 older versions asked about, the newest first" {
    run call 'port_ro() { PORT_LAST_OUT=$(rows 9 nodejs); }
        port_binary_status() { echo "$1" >>"${T}/asked"; echo no; }
        port_binary_sibling nodejs9; paste -s -d " " "${T}/asked"'
    [ "${output}" = "nodejs8 nodejs7 nodejs6 nodejs5" ]
}

@test "settings_grep: every file read, past a batch of 200 and in the last one" {
    mkdir -p "${T}/files"
    local i
    for ((i = 1; i <= 201; i++)); do echo nothing >"${T}/files/$(printf '%03d' "${i}")"; done
    for i in 001 200 201; do echo needle >"${T}/files/${i}"; done
    run call 'printf "%s\0" "${T}"/files/* | settings_grep -e needle | sed "s#.*/##" | paste -s -d " " -'
    [ "${output}" = "001 200 201" ]
}

# --- Values right at a boundary ----------------------------------------------------

@test "format_duration: 59 s, 1 min, 59 min, 1 h" {
    run call 'for s in 0 59 60 3599 3600; do format_duration "${s}"; done | paste -s -d "|" -'
    [ "${output}" = "0 s|59 s|1 min|59 min|1 h 00 min" ]
}

@test "status_sessions: an outcome of 110 characters is whole, 111 are cut" {
    local script='session_outcome() { cat >/dev/null; printf "maintain\t-\t%s\t60\n" "$(printf "%0*d" "${N}" 0)"; }
        N=$1; : >"${LOG_DIR}/praetorian_20260102_030405.log"; status_sessions'
    run call "${script}" 110
    [[ "${output}" == *"2026-01-02 03:04"*" $(printf '%0110d' 0) (1 min)"* ]] || false
    run call "${script}" 111
    [[ "${output}" == *" $(printf '%0107d' 0)… (1 min)"* ]] || false
}

@test "path_clean and link_hops: .. never goes above /, a link loop stops after 8 hops" {
    run call 'for p in /a/b/../c /../a /a/../../b/./c// /a/.. /; do path_clean "${p}"; done | paste -s -d "|" -'
    [ "${output}" = "/a/c|/a|/b/c|/|/" ]
    ln -s loop2 "${T}/loop1"
    ln -s loop1 "${T}/loop2"
    run call 'link_hops "${T}/loop1" | wc -l | tr -d " "'
    [ "${output}" = "8" ]
}

@test "latest_terraform_port: 1.10 after 1.9, asked from port without a list, a default without an answer" {
    run call 'port_ro() { PORT_LAST_OUT=$(printf "terraform-1.9\nterraform-1.21\nterraform-1.3"); }
        latest_terraform_port "$(printf "terraform-1.9\nterraform-1.10\nterraform-2")"; echo
        latest_terraform_port ""; echo; port_ro() { PORT_LAST_OUT=""; }; latest_terraform_port ""'
    [ "${output}" = $'terraform-1.10\nterraform-1.21\nterraform-1.16' ]
}

# --- What a guard refuses ----------------------------------------------------------

@test "port_bin_trusted: root-owned up to / → trusted; one directory that isn't, or a relative path → not" {
    # find is a fake: it says "ok" for a path only root can write to.
    local script='find() { [[ "$2" == "${BAD:-none}" ]] || echo ok; }; if port_bin_trusted; then echo trusted; else echo refused; fi'
    export PRAETORIAN_PORT_PREFIX=/x/local
    run call "${script}"
    [ "${output}" = "trusted" ]
    local bad
    for bad in /x/local/bin/port /x/local/bin /x/local /x /; do
        BAD=${bad} run call "${script}"
        [ "${output}" = "refused" ]
    done
    PRAETORIAN_PORT_PREFIX=opt/local run call "${script}"
    [ "${output}" = "refused" ]
}

@test "restore_cask_backup: no copy, or a copy that is gone → the Caskroom entry isn't touched" {
    mkdir -p "${T}/Caskroom/foo/1.0"
    run call 'CASK_BACKUP_DEST="${T}/Caskroom/foo"; restore_cask_backup || echo "none: $?"
        CASK_BACKUP="${T}/gone"; restore_cask_backup || echo "gone: $?"'
    [ "${output}" = $'none: 1\ngone: 1' ]
    [ -d "${T}/Caskroom/foo/1.0" ]
}

@test "a session cut short during a cask reinstall → its Caskroom entry is put back" {
    mkdir -p "${T}/Caskroom" "${T}/copy/1.0"
    run call 'CASK_BACKUP="${T}/copy"; CASK_BACKUP_DEST="${T}/Caskroom/foo"; CLEAN_EXIT=true; exit 130'
    [ "${status}" -eq 130 ]
    [ -d "${T}/Caskroom/foo/1.0" ]
    [ ! -e "${T}/copy" ]
}

@test "quarantine_add: the same package is written once; its cask namesake is another one" {
    run call 'quarantine_add foo formula build x; quarantine_add foo formula build x
        quarantine_add foo cask build x; cut -f1,2 "${QUARANTINE_FILE}"; echo "${#NEWLY_QUARANTINED[@]}"'
    [ "${status}" -eq 0 ]
    [ "${output}" = $'foo\tformula\nfoo\tcask\n2' ]
}

@test "quarantine_prune: the toolchain is recorded under its own name" {
    run call 'has_full_xcode() { true; }; quarantine_prune; cat "${TOOLCHAIN_FILE}"
        has_full_xcode() { false; }; quarantine_prune; cat "${TOOLCHAIN_FILE}"'
    [ "${output}" = $'xcode\nclt' ]
}

@test "port_binary_status: unexpected platform, version or revision → unknown, nothing requested" {
    local script='uname() { case "$1" in -m) echo "${ARCH:-x86_64}" ;; -r) echo "${KERNEL:-24.6.0}" ;; esac; }
        port_meta() { printf "%s\t%s\thttps://x.org\tMIT\n" "${VERSION-1.0}" "${REVISION-0}"; }
        port_default_variants() { :; }; curl() { echo "$*" >>"${T}/requests"; return 22; }
        port_binary_status foo'
    ARCH=ppc run call "${script}"
    [ "${output}" = "unknown" ]
    KERNEL=weird run call "${script}"
    [ "${output}" = "unknown" ]
    VERSION='1.0/../x' run call "${script}"
    [ "${output}" = "unknown" ]
    REVISION='0;x' run call "${script}"
    [ "${output}" = "unknown" ]
    [ ! -e "${T}/requests" ]
    # The same call with nothing wrong does ask.
    run call "${script}"
    [ -s "${T}/requests" ]
}

@test "sbom_python: Apple's python3 stub isn't run without developer tools; another python3 is" {
    local script='xcode-select() { return 1; }; uname() { echo "${OS:-Darwin}"; }
        command() { if [[ "$*" == "-v python3" ]]; then echo "${PY}"; else builtin command "$@"; fi; }
        sbom_python_works() { echo "$1" >>"${T}/run"; }
        sbom_python || echo "none"'
    PY=/usr/bin/python3 run call "${script}"
    [ "${output}" = "none" ]
    PY="" run call "${script}"
    [ "${output}" = "none" ]
    [ ! -e "${T}/run" ]
    PY=/opt/local/bin/python3 run call "${script}"
    [ "${output}" = "/opt/local/bin/python3" ]
    OS=Linux PY=/usr/bin/python3 run call "${script}"
    [ "${output}" = "/usr/bin/python3" ]
}

@test "sbom_pipx_home: PIPX_HOME, then ~/.local/pipx, then ~/Library's; none → empty" {
    unset PIPX_HOME
    run call sbom_pipx_home
    [ "${output}" = "" ]
    mkdir -p "${HOME}/Library/Application Support/pipx/venvs"
    run call sbom_pipx_home
    [ "${output}" = "${HOME}/Library/Application Support/pipx" ]
    mkdir -p "${HOME}/.local/pipx/venvs"
    run call sbom_pipx_home
    [ "${output}" = "${HOME}/.local/pipx" ]
    PIPX_HOME=/elsewhere run call sbom_pipx_home
    [ "${output}" = "/elsewhere" ]
}

@test "--limit or --exclude without --migrate-all, a hole in --exclude's list → refused, nothing run" {
    local args
    for args in "--limit 2" "--exclude wget" "--migrate wget --limit 2" "--migrate wget --exclude jq"; do
        # shellcheck disable=SC2086  # split on purpose
        run "${PRAETORIAN}" ${args}
        [ "${status}" -eq 1 ]
        [[ "${output}" == *"--limit and --exclude only go with --migrate-all"* ]] || false
    done
    for args in "" "," ",wget" "wget," "wget,,jq" $'wget\njq' wget=wget; do
        run "${PRAETORIAN}" --migrate-all --exclude "${args}"
        [ "${status}" -eq 1 ]
        [[ "${output}" == *"--exclude expects formula names separated by commas"* ]] || false
    done
    [ ! -s "${BREW_CALLS}" ]
}

@test "started through a relative symbolic link → its lib/ is found" {
    mkdir -p "${T}/repo" "${T}/bin"
    cp -R "${BATS_TEST_DIRNAME}/../praetorian" "${BATS_TEST_DIRNAME}/../lib" "${T}/repo/"
    chmod -R go-w "${T}/repo"
    ln -s ../repo/praetorian "${T}/bin/praetorian"
    ln -s praetorian "${T}/bin/again"
    # Not from the repository: its own lib/ would be found.
    cd "${T}"
    run "${T}/bin/again" --help
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"Usage: praetorian"* ]] || false
}

@test "caffeinate: no read-only mode keeps the Mac awake, --prune does" {
    printf '#!/bin/sh\necho "$*" >>"%s/awake"\n' "${T}" >"${T}/caffeinate"
    chmod +x "${T}/caffeinate"
    export PATH="${T}:${PATH}"
    unset PRAETORIAN_CAFFEINATED
    local mode
    for mode in --migration-report --status --doctor --sbom; do
        run "${PRAETORIAN}" "${mode}"
        [ ! -e "${T}/awake" ]
    done
    run "${PRAETORIAN}" --prune
    [[ "$(cat "${T}/awake")" == "-i "*"/praetorian --prune" ]] || false
}

# --- Automatic fixes ---------------------------------------------------------------

@test "auto_fix: a broken library's formula rebuilt once, never the one being upgraded, nothing unlinked" {
    run call 'brew() { echo "brew $*"; }; run_step() { shift; echo "step $*"; }
        out=$(printf "Referenced from: <X> /p/Cellar/%s/1/lib/a.dylib\n" foo bar bar)
        auto_fix "${out}" foo && echo "fixed"; auto_fix "${out}" foo || echo "nothing more"'
    [ "${output}" = $'step brew reinstall --formula bar\nfixed\nnothing more' ]
}

@test "upgrade_formula: an upgrade that worked is never \"fixed\", whatever its output says" {
    run call 'STEP_OUT="brew unlink foo"; run_step() { echo "step $1"; }; auto_fix() { echo "fix"; return 1; }; upgrade_formula foo'
    [ "${output}" = "step Upgrading formula foo" ]
}

@test "broken_linkage_formulas: this session's build logs are read, older ones aren't" {
    local logs="${HOME}/Library/Logs/Homebrew"
    mkdir -p "${logs}/new" "${logs}/old"
    echo 'Referenced from: <X> /p/Cellar/newlib/1/lib/a.dylib' >"${logs}/new/01.log"
    echo 'Referenced from: <X> /p/Cellar/oldlib/1/lib/a.dylib' >"${logs}/old/01.log"
    touch -t 202001010000 "${logs}/old/01.log"
    touch -t 202101010000 "${T}/stamp"
    run call 'SESSION_STAMP="${T}/stamp"; broken_linkage_formulas ""'
    [ "${output}" = "newlib" ]
    # No session yet: nothing to compare the logs with.
    run call 'broken_linkage_formulas "" || true'
    [ "${output}" = "" ]
}

@test "relink_if_needed: only a formula that was unlinked, once; a failed link is said" {
    run call 'brew() { echo "$*" >>"${T}/brew"; return "${RC:-0}"; }; relink_if_needed; AUTO_RELINK=foo; relink_if_needed; relink_if_needed
        cat "${T}/brew"'
    [ "${output}" = "link foo" ]
    run call 'brew() { return 1; }; AUTO_RELINK=foo; relink_if_needed'
    [[ "${output}" == *"Couldn't link foo back: run \"brew link foo\"."* ]] || false
}

@test "save_build_logs: a dry-run, no session or no new log → no archive and no warning" {
    local logs="${HOME}/Library/Logs/Homebrew" script
    mkdir -p "${logs}/foo"
    echo log >"${logs}/foo/01.log"
    # Made in each call: praetorian deletes it when it ends.
    script='SESSION_STAMP="${T}/stamp"; touch -t 202101010000 "${SESSION_STAMP}"; eval "${1:-}"; save_build_logs; ls "${LOG_DIR}" | grep -c buildlogs || true'
    run call "${script}"
    [ "${output}" = "1" ]
    rm -rf "${HOME}/praetorian"
    run call "${script}" 'DRY_RUN=true'
    [ "${output}" = "0" ]
    run call "${script}" 'SESSION_STAMP=""'
    [ "${output}" = "0" ]
    touch -t 202001010000 "${logs}/foo"
    run call "${script}"
    [ "${output}" = "0" ]
    rm -r "${logs}"
    run call "${script}"
    [ "${output}" = "0" ]
}

# --- MacPorts ----------------------------------------------------------------------

@test "port_error_lines: the first 3 errors, otherwise the last 3 lines, otherwise says there is none" {
    run call 'port_error_lines "$(printf "x\nError: a\nError: b\nError: c\nError: d")"; echo "|"
        port_error_lines "$(printf "one\ntwo\n\nthree\nfour")"; echo "|"; port_error_lines ""'
    [ "${output}" = $'Error: a Error: b Error: c |\ntwo three four |\nno error message' ]
}

@test "block_port_platform: MacPorts' own line when there is one, a sentence otherwise" {
    run call 'block_port_platform "Error: Current platform \"darwin 25\" does not match expected platform \"darwin 24\""'
    [[ "${output}" == *'Why        : Error: Current platform "darwin 25"'* ]] || false
    run call 'block_port_platform ""'
    [[ "${output}" == *"Why        : macOS moved to a new major version since MacPorts was installed."* ]] || false
}

@test "port_path_check: MacPorts missing from the PATH → said, in the PATH or unattended → silent" {
    run call port_path_check
    [[ "${output}" == *"${T}/opt/bin isn't in your PATH"* ]] || false
    run call 'UNATTENDED=true; port_path_check'
    [ "${output}" = "" ]
    PATH="${PATH}:${T}/opt/bin" run call port_path_check
    [ "${output}" = "" ]
}

@test "port_check_upgrade: each port still outdated gets its own reason" {
    local script='save_port_logs() { :; }; port_refresh_outdated() { OUTDATED_PORTS=$(printf "a\nb\nc"); }
        quarantine_add() { echo "$1: $4"; }; STEP_OUT=$1; STEP_FAIL=1; FAILED_STEPS=(x); port_check_upgrade 0 a b c d'
    run call "${script}" $'Error: Failed to build a: command failed\nError: Processing of port b failed'
    [[ "${output}" == *"1 port(s) upgraded, 3 failed: a b c"* ]] || false
    [[ "${output}" == *$'a: failed at the "build" phase\nb: upgrade failed\nc: failed dependency: a b'* ]] || false
    run call "${script}" "no error line"
    [[ "${output}" == *"a: still outdated after port upgrade (see the log)"* ]] || false
}

@test "coexistence: only with both managers; 15 formulae listed, the 16th counted" {
    local script='HAS_BREW=$1 HAS_PORT=$2; N=${3:-0}; mkdir -p "${T}/p/bin" "${PORT_PREFIX}/bin"
        brew() { case "$1" in --prefix) echo "${T}/p" ;; leaves) rows "${N}" f ;; esac; }
        for ((n = 1; n <= N; n++)); do ln -sf "../Cellar/f${n}/1/bin/c${n}" "${T}/p/bin/c${n}"; : >"${PORT_PREFIX}/bin/c${n}"; done
        coexistence'
    run call "${script}" true false
    [ "${output}" = "" ]
    run call "${script}" false true
    [ "${output}" = "" ]
    run call "${script}" true true 15
    [[ "${output}" == *"15 Homebrew formula(e)"* ]] || false
    [[ "${output}" != *"more, see the log"* ]] || false
    run call "${script}" true true 16
    [[ "${output}" == *"16 Homebrew formula(e)"*"… 1 more, see the log"* ]] || false
}

@test "maintenance_macports: unused dependencies said when there are some, not otherwise" {
    local script='port_health() { :; }; port_sudo_available() { :; }; run_step() { :; }
        port_refresh_outdated() { OUTDATED_PORTS=""; }
        port_ro() { PORT_LAST_OUT=""; [[ "$*" != "echo leaves" ]] || PORT_LAST_OUT=$1x; [[ -n "${LEAVES}" ]] || PORT_LAST_OUT=""; }
        maintenance_macports'
    LEAVES="" run call "${script}"
    [[ "${output}" == *"Ports up to date"* ]] || false
    [[ "${output}" != *"no longer used"* ]] || false
    LEAVES=1 run call "${script}"
    [[ "${output}" == *"1 port(s) installed as a dependency and no longer used"* ]] || false
}

@test "plan_binary_note: 40 ports checked by one report, the 41st only counted" {
    run call 'port_binary_status() { echo no; }; plan_binary_note $(rows 41 p)
        echo "${PLAN_BINARY_CHECKED} ${PLAN_BINARY_SKIPPED} ${PLAN_BNOTE##* }"'
    [ "${output}" = "40 1 p40]" ]
}

@test "--migration-report: a known trap whose ports have no binary → noted, with the notes' legend" {
    # An Intel Mac everywhere: the architecture decides which archive is
    # looked for.
    mkdir -p "${T}/sys" "${PRAETORIAN_PORT_PREFIX}/bin"
    printf '#!/bin/sh\ncase "$1" in -m) echo x86_64 ;; -r) echo 24.6.0 ;; *) PATH=/usr/bin:/bin exec uname "$@" ;; esac\n' >"${T}/sys/uname"
    chmod +x "${T}/sys/uname"
    cp "${BATS_TEST_DIRNAME}/stubs/port" "${PRAETORIAN_PORT_PREFIX}/bin/port"
    export BREW_LEAVES=step PORT_AVAILABLE="step step-cli step-ca" CURL_PACKAGES=""
    PATH="${T}/sys:${PATH}" run "${PRAETORIAN}" --migration-report
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"step → step-cli,step-ca"*"[no binary for this Mac: step-cli step-ca]"* ]] || false
    [[ "${output}" == *"The [ ] notes will block the migration"* ]] || false
}

@test "--migration-report: the notes' legend for a formula with no port; no word on binaries nobody checked" {
    mkdir -p "${PRAETORIAN_PORT_PREFIX}/bin"
    cp "${BATS_TEST_DIRNAME}/stubs/port" "${PRAETORIAN_PORT_PREFIX}/bin/port"
    export BREW_PREFIX="${T}/brew" BREW_LEAVES=foo PORT_AVAILABLE=wget
    run "${PRAETORIAN}" --migration-report
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"foo"* ]] || false
    [[ "${output}" != *"notes will block"* ]] || false
    [[ "${output}" != *"Precompiled binaries"* ]] || false
    echo "export PATH=\"${BREW_PREFIX}/opt/foo/bin:\${PATH}\"" >"${HOME}/.zshrc"
    run "${PRAETORIAN}" --migration-report
    [[ "${output}" == *"foo ["*"The [ ] notes will block the migration"* ]] || false
    BREW_LEAVES=wget run "${PRAETORIAN}" --migration-report
    [[ "${output}" == *"Precompiled binaries"*"1 port(s) checked"* ]] || false
    [[ "${output}" != *"not checked"* ]] || false
}

@test "plan_resolve_differ: 10 homepages asked about, \"the first 10\" said from the 11th; notes keep their legend" {
    local script='homepage_consent() { echo "$2"; return 1; }
        us=$(printf "\037")
        for ((n = 1; n <= $1; n++)); do PLAN_DIFFER_RAW+=("f${n}${us}a${us}b${us}$2${us}"); done
        PLAN_HAS_NOTES=false; plan_resolve_differ; echo "notes=${PLAN_HAS_NOTES}"'
    run call "${script}" 10 ""
    [[ "${output}" == *"10 formula(e)"*"notes=false" ]] || false
    [[ "${output}" != *"the first"* ]] || false
    run call "${script}" 11 " [a note]"
    [[ "${output}" == *"11 formula(e)"*"(the first 10)"*"notes=true" ]] || false
}

@test "migrate_check_external: a dry-run says what a real run would do, not that it was done" {
    local script='f=foo short=foo spec_ports=foo,bar; formula_external_users() { echo "a program"; }; DRY_RUN=$1; migrate_check_external'
    run call "${script}" true
    [[ "${output}" == *"Nothing was done (dry-run): a real run would install foo + bar"* ]] || false
    run call "${script}" false
    [[ "${output}" == *"foo + bar installed with MacPorts; foo was NOT uninstalled"* ]] || false
}

@test "migrate_check_external: the advice fits the users: pipx, npm, a library, or both" {
    local script='f=$1 short=$1 spec_ports=x; USERS=$2; formula_external_users() { echo "${USERS}"; }; migrate_check_external'
    run call "${script}" python@3.13 "pipx environment poetry"
    [[ "${output}" == *"→ pipx: pipx reinstall"* ]] || false
    [[ "${output}" != *"load its libraries"* ]] || false
    run call "${script}" python@3.13 "~/bin/embed (loads Python.framework)"
    [[ "${output}" == *"→ pipx: "*"; those that load its libraries: build or install them again"* ]] || false
    run call "${script}" node "~/bin/shell (loads libnode.141.dylib)"
    [[ "${output}" == *"→ npm: "*"; those that load its libraries"* ]] || false
    run call "${script}" node@22 "~/bin/shell (loads libnode.127.dylib)"
    [[ "${output}" == *"→ npm: "*"; those that load its libraries"* ]] || false
    run call "${script}" gmp "~/bin/ruby (loads libgmp.10.dylib)"
    [[ "${output}" == *"→ Build or install them again without Homebrew's gmp"* ]] || false
    [[ "${output}" != *"those that load"* ]] || false
}

# --- Session -----------------------------------------------------------------------

@test "disk space: right at the minimum it runs, under it it's blocked, warned below 20 GB" {
    local script='free_space_gb() { echo "${GB}"; }; eval "${1:-}"; check_disk_space; if disk_space_ok; then echo "still ok"; fi'
    GB=20 run call "${script}"
    [ "${output}" = "still ok" ]
    GB=19 run call "${script}"
    [[ "${output}" == *"Only 19 GB free: a big build could fill the disk."*"still ok" ]] || false
    GB=10 run call "${script}"
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"still ok" ]] || false
    GB=9 run call "${script}"
    [ "${status}" -eq 1 ]
    [[ "${output}" == *"BLOCKED: not enough disk space (9 GB free, minimum 10 GB)"* ]] || false
    GB=9 run call "${script}" DRY_RUN=true
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"a real session would be blocked (minimum 10 GB)."*"still ok" ]] || false
    GB="" run call "${script}"
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"Free disk space unknown"*"still ok" ]] || false
    # Used up during the session.
    GB=10 run call "${script/if disk_space_ok/GB=9; if disk_space_ok}"
    [[ "${output}" != *"still ok"* ]] || false
}

@test "run_step: the output is in the log while the step runs, each line once" {
    run call 'exec 3</dev/null
        talk() { local i; echo "first line"; for ((i = 0; i < 200; i++)); do
            if grep -q "^first line" "${LOG_FILE}"; then echo "seen live"; return 0; fi; sleep 0.05; done; return 1; }
        run_step "a step" talk; grep -c "^first line" "${LOG_FILE}"; grep -c "^seen live" "${LOG_FILE}"'
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"a step"*$'\n1\n1' ]] || false
}

@test "add_problem: the same problem is kept once" {
    run call 'for p in a b a b c; do add_problem "${p}"; done; echo "${PROBLEMS[*]}"'
    [ "${output}" = "a b c" ]
}

@test "notify_wanted: never on a dry-run, always unattended, from a terminal after 300 s or the value given" {
    # date answers "session start + SPENT".
    local script='date() { echo $((SESSION_START + SPENT)); }; UNATTENDED=false; eval "${1:-}"
        if notify_wanted; then echo yes; else echo no; fi'
    SPENT=299 run call "${script}"
    [ "${output}" = "no" ]
    SPENT=300 run call "${script}"
    [ "${output}" = "yes" ]
    SPENT=300 run call "${script}" DRY_RUN=true
    [ "${output}" = "no" ]
    SPENT=0 run call "${script}" UNATTENDED=true
    [ "${output}" = "yes" ]
    SPENT=59 PRAETORIAN_NOTIFY_AFTER=060 run call "${script}"
    [ "${output}" = "no" ]
    SPENT=60 PRAETORIAN_NOTIFY_AFTER=060 run call "${script}"
    [ "${output}" = "yes" ]
    SPENT=299 PRAETORIAN_NOTIFY_AFTER=soon run call "${script}"
    [ "${output}" = "no" ]
    SPENT=9999 run call "${script}" MODE=status
    [ "${output}" = "no" ]
}

@test "find_unused_apps: more than 180 days unused → listed; no date, an unreadable one or 180 days → not" {
    # A copy of praetorian that looks in a folder of the test. The date of
    # each app is its epoch, in the app itself.
    mkdir -p "${T}/repo" "${T}/Apps"
    cp -R "${BATS_TEST_DIRNAME}/../lib" "${T}/repo/"
    sed "s#^readonly APP_DIR=.*#readonly APP_DIR=\"${T}/Apps\"#" "${PRAETORIAN}" >"${T}/repo/praetorian"
    chmod -R go-w "${T}/repo"
    PRAETORIAN="${T}/repo/praetorian"
    local script='mdls() { cat "${!#}/date"; }
        date() { case "$1" in -j) [[ "$4" != bad ]] && echo "$4" ;; +%s) echo 100000000 ;; *) command date "$@" ;; esac; }
        find_unused_apps; grep -c "app(s) without a Spotlight" "${LOG_FILE}" || true'
    app() {
        mkdir -p "${T}/Apps/$1.app"
        printf '%s' "$2" >"${T}/Apps/$1.app/date"
    }
    # 180 days: 15552000 s.
    app Edge 84448000
    app Recent 99999999
    app Broken bad
    run call "${script}"
    [[ "${output}" == *"No app unused for more than 6 months."*$'\n0' ]] || false
    app Old 84447999
    app Never "(null)"
    app Blank ""
    run call "${script}"
    [[ "${output}" == *"1 app(s) not used for more than 6 months:"*"- Old (180 d)"*$'\n1' ]] || false
    [[ "${output}" != *"Edge"* ]] || false
}

@test "sbom_run: Python stopping halfway → code 2, the partial file is never taken for an SBOM" {
    printf '#!/usr/bin/env bash\ncat >/dev/null\necho "{" >"$4"\nexit 1\n' >"${T}/py"
    chmod +x "${T}/py"
    run call 'sbom_python() { echo "${T}/py"; }; sbom_collect() { :; }; rc=0; sbom_run || rc=$?; echo "rc=${rc}"; ls -A "${LOG_DIR}" | grep -c sbom || true'
    [[ "${output}" == *"The SBOM couldn't be written"*$'rc=2\n0' ]] || false
}

@test "status: nothing consistent, nothing left over → no list of 0 formulae" {
    run call 'printf "foo\tfoo\t1\n" >"${MIGRATED_FILE}"; HAS_BREW=true ST_FORMULAE=foo ST_PORT_OK=false; status_migrated
        brew_build_needed() { echo asked; }; ST_LEAVES=foo ST_ON_REQUEST=foo; status_leftovers'
    [[ "${output}" == *"formula still installed in Homebrew"*"None." ]] || false
    [[ "${output}" != *"0 formula(e)"* ]] || false
}

@test "acquire_lock: another session took the lock between the check and the rename → put back untouched" {
    run call 'mkdir -p "${LOCK_DIR}"; echo 4242 >"${LOCK_DIR}/pid"; lock_holder_alive() { false; }
        lock_pid() { if [[ "$1" == "${LOCK_DIR}" ]]; then echo 99999; else cat "$1/pid"; fi; }; acquire_lock'
    [ "${status}" -eq 1 ]
    [[ "${output}" == *"was taken over in the meantime"* ]] || false
    [ "$(call 'cat "${LOCK_DIR}/pid"')" = 4242 ]
}

@test "macos_version_record: an unknown version doesn't erase the known one" {
    run call 'macos_version_record 26.1; macos_version_record ""; cat "${MACOS_VERSION_FILE}"'
    [ "${output}" = "26.1" ]
}

@test "has_full_xcode: Xcode selected anywhere counts; the Command Line Tools alone don't" {
    run call 'xcode-select() { echo /Volumes/x/Xcode-beta.app/Contents/Developer; }; has_full_xcode'
    [ "${status}" -eq 0 ]
    # Installed at the standard place, it counts whatever is selected.
    local want=1
    [[ ! -d /Applications/Xcode.app ]] || want=0
    run call 'xcode-select() { echo /Library/Developer/CommandLineTools; }; has_full_xcode'
    [ "${status}" -eq "${want}" ]
}

@test "platform_notes: only on an Intel Mac with Homebrew, and MacPorts not advised when it's there" {
    local script='uname() { echo "${ARCH}"; }; ARCH=$1; HAS_BREW=$2; HAS_PORT=$3; platform_notes'
    run call "${script}" x86_64 true true
    [[ "${output}" == *"Intel Mac: Homebrew no longer ships bottles"*"lists what can move there"* ]] || false
    [[ "${output}" != *"Long-term fix"* ]] || false
    run call "${script}" x86_64 true false
    [[ "${output}" == *"Long-term fix: MacPorts"* ]] || false
    run call "${script}" x86_64 false true
    [ "${output}" = "" ]
    run call "${script}" arm64 true true
    [ "${output}" = "" ]
}

@test "check_prerequisites: MacPorts advised on Intel, an incomplete MacPorts is said" {
    local script='detect_managers() { :; }; uname() { echo "${ARCH}"; }; ARCH=$1; HAS_BREW=$2; HAS_PORT=$3; check_prerequisites'
    run call "${script}" x86_64 false false
    [ "${status}" -eq 1 ]
    [[ "${output}" == *"MacPorts (recommended on an Intel Mac"* ]] || false
    run call "${script}" arm64 false false
    [ "${status}" -eq 1 ]
    [[ "${output}" != *"recommended on an Intel Mac"* ]] || false
    mkdir -p "${PRAETORIAN_PORT_PREFIX}"
    run call "${script}" arm64 true false
    [[ "${output}" == *"incomplete MacPorts install?"* ]] || false
    run call "${script}" arm64 true true
    [[ "${output}" != *"incomplete MacPorts"* ]] || false
    rmdir "${PRAETORIAN_PORT_PREFIX}"
    run call "${script}" arm64 true false
    [[ "${output}" != *"incomplete MacPorts"* ]] || false
}

# --- What is said on screen --------------------------------------------------------

@test "remediation_hints: each quarantine cause gets its own advice, and only that one" {
    # quarantine_list <cause> <type>: "pkgs" for the one asked.
    local script='echo x >"${QUARANTINE_FILE}"; want=$1; HAS_PORT=${2:-false}
        quarantine_list() { [[ "$1/$2" == "${want}" ]] && echo pkgs; return 0; }
        remediation_hints | sed "\$d"'
    run call "${script}" xcode/
    [ "${#lines[@]}" -eq 3 ]
    [[ "${output}" == *"pkgs: install Xcode"* ]] || false
    run call "${script}" requirement/
    [ "${#lines[@]}" -eq 3 ]
    [[ "${output}" == *"pkgs: Homebrew can't build them"* ]] || false
    run call "${script}" pkg/
    [ "${#lines[@]}" -eq 3 ]
    [[ "${output}" == *"pkgs: run brew upgrade --cask"* ]] || false
    run call "${script}" build/formula
    [ "${#lines[@]}" -eq 3 ]
    [[ "${output}" == *"pkgs: build failing despite"* ]] || false
    run call "${script}" build/formula true
    [ "${#lines[@]}" -eq 4 ]
    [[ "${output}" == *"praetorian --migrate <formula>"* ]] || false
    run call "${script}" /port
    [ "${#lines[@]}" -eq 4 ]
    [[ "${output}" == *"pkgs (MacPorts): port log"* ]] || false
    run call "${script}" none/none
    [ "${output}" = "" ]
}

@test "prune --quiet: the names are on screen before the question" {
    run call 'QUIET=true UNATTENDED=false; prune_candidates() { PRUNE_CANDIDATES=$(printf "old1\nold2"); }
        prune_confirm() { echo "asked: $1"; return 1; }; prune_brew'
    [ "${output}" = $'Round 1, unused formulae: old1 old2\nasked: Uninstall these 2 formula(e)?' ]
    run call 'UNATTENDED=false; prune_candidates() { PRUNE_CANDIDATES=old1; }; prune_confirm() { return 1; }; prune_brew'
    [[ "${output}" != *"unused formulae: old1"* ]] || false
}

@test "doctor: \"all fine\" is never said next to a problem" {
    export PRAETORIAN_DOCTOR_ROOT="${T}/root"
    local jvms="${T}/root/Library/Java/JavaVirtualMachines"
    mkdir -p "${jvms}" "${T}/p/Cellar/real/1.0"
    run call 'doctor_jvm; doctor_cellar_empty "${T}/p"; echo "problems=${DOCTOR_PROBLEMS}"'
    [[ "${output}" == *"no broken JDK link"*"no empty formula directory"*"problems=0" ]] || false
    ln -s /nonexistent "${jvms}/dead.jdk"
    mkdir "${T}/p/Cellar/empty"
    run call 'doctor_jvm; doctor_cellar_empty "${T}/p"; echo "problems=${DOCTOR_PROBLEMS}"'
    [[ "${output}" == *"problems=2" ]] || false
    [[ "${output}" != *"no broken JDK link"* ]] || false
    [[ "${output}" != *"no empty formula directory"* ]] || false
}

@test "a dry-run says so, a real session doesn't" {
    run "${PRAETORIAN}" --dry-run
    [[ "${output}" == *"Dry-run mode: no change will be applied."* ]] || false
    run "${PRAETORIAN}"
    [[ "${output}" != *"Dry-run mode"* ]] || false
}

@test "doctor_path: an empty PATH entry isn't a problem, a dead one is reported once" {
    run call 'PATH="/usr/bin:/bin::/nonexistent/dir:/nonexistent/dir/:"; doctor_path /p; echo "problems=${DOCTOR_PROBLEMS} notices=${DOCTOR_NOTICES}"'
    [[ "${output}" == *"/nonexistent/dir"*"problems=0 notices=1" ]] || false
}

@test "doctor_untrusted_casks: a Caskroom that isn't there → none; casks without a receipt are logged" {
    run call 'brew() { echo "${T}/gone"; }; doctor_untrusted_casks'
    [[ "${output}" == *"Casks: none installed."* ]] || false
    mkdir -p "${T}/Caskroom/old"
    run call 'brew() { echo "${T}/Caskroom"; }; doctor_untrusted_casks; grep -c "not checked): 1" "${LOG_FILE}"'
    [[ "${output}" == *"(1 too old to tell, not checked)"*$'\n1' ]] || false
}

@test "doctor: migrated ports, each problem alone; Homebrew without a prefix is said" {
    local script='migrated_port_names() { printf "a\nb\n"; }; port_ro() { PORT_LAST_OUT=$(if [[ "$3" == requested ]]; then echo "${REQ}"; else echo "${INST}"; fi); }
        doctor_port_requested; echo "problems=${DOCTOR_PROBLEMS}"'
    REQ=$'a\nb' INST=$'a\nb' run call "${script}"
    [[ "${output}" == *"the 2 migrated port(s) are installed"*"problems=0" ]] || false
    REQ=a INST=$'a\nb' run call "${script}"
    [[ "${output}" == *"1 migrated port(s) marked as a dependency only"*"problems=1" ]] || false
    [[ "${output}" != *"aren't installed any more"* ]] || false
    REQ=a INST=a run call "${script}"
    [[ "${output}" == *"1 port(s) recorded as migrated aren't installed any more"*"problems=1" ]] || false
    [[ "${output}" != *"marked as a dependency only"* ]] || false
    run call 'HAS_BREW=true; doctor_brew_prefix() { :; }; doctor_run'
    [[ "${output}" == *"brew --prefix failed: Homebrew checks skipped"* ]] || false
    [[ "${output}" != *"Homebrew not found"* ]] || false
}

# --- Homebrew's Python, for pipx environments --------------------------------------

@test "brew_python_of: every place a Homebrew Python is used from, nothing for the others" {
    run call 'for p in /p/opt/python@3.13/bin /p/Cellar/python@3.12/3.12.1/bin /p/opt/python3/bin /p/Cellar/python/3 \
            /p/Frameworks/Python.framework/Versions/3.11/bin /p/Frameworks/Python.framework/Versions/Current/bin \
            /p/opt/node/bin /usr/bin; do echo "$(brew_python_of "${p}" /p 3.10)"; done | paste -s -d "|" -
        echo "[$(brew_python_of /p/opt/python/bin /p "")][$(brew_python_of /p/opt/python@3.13/bin "" 3.13)]"'
    [ "${lines[0]}" = "python@3.13|python@3.12|python@3.10|python@3.10|python@3.11|||" ]
    [ "${lines[1]}" = "[][]" ]
}

@test "venv_inspect: a link through <prefix>/bin is Homebrew's when it's gone or the formula is there" {
    local venv="${T}/venv" p="${T}/p"
    mkdir -p "${venv}/bin" "${p}/bin" "${p}/opt"
    printf 'home = %s\nversion = 3.13.1\n' "${p}/bin" >"${venv}/pyvenv.cfg"
    ln -s "${p}/bin/python3.13" "${venv}/bin/python"
    local script='venv_inspect "${T}/venv" "${T}/p"; echo "${VENV_FORMULA:-none} ${VENV_BROKEN}"'
    run call "${script}"
    [ "${output}" = "python@3.13 true" ]
    # python.org's installer links its Python in /usr/local/bin too.
    printf '#!/bin/sh\n' >"${p}/bin/python3.13"
    chmod +x "${p}/bin/python3.13"
    run call "${script}"
    [ "${output}" = "none false" ]
    mkdir "${p}/opt/python@3.13"
    run call "${script}"
    [ "${output}" = "python@3.13 false" ]
    # No Homebrew: a dead link in /bin isn't its Python.
    ln -sf /bin/python3.13-gone "${venv}/bin/python"
    run call 'venv_inspect "${T}/venv" ""; echo "${VENV_FORMULA:-none} ${VENV_BROKEN}"'
    [ "${output}" = "none true" ]
}

# --- praetorian-schedule -----------------------------------------------------------

@test "schedule: praetorian not executable, or a symbolic link, next to the script → refused" {
    umask 022
    export LAUNCHCTL_CALLS="${T}/launchctl_calls"
    local repo="${T}/src"
    mkdir "${repo}"
    cp "${BATS_TEST_DIRNAME}/../praetorian" "${BATS_TEST_DIRNAME}/../praetorian-schedule" "${repo}/"
    chmod 644 "${repo}/praetorian"
    run "${repo}/praetorian-schedule" install
    [ "${status}" -eq 1 ]
    [[ "${output}" == *"praetorian not found next to this script"*"or not executable"* ]] || false
    chmod 755 "${repo}/praetorian"
    mv "${repo}/praetorian" "${T}/elsewhere"
    ln -s "${T}/elsewhere" "${repo}/praetorian"
    run "${repo}/praetorian-schedule" install
    [ "${status}" -eq 1 ]
    [[ "${output}" == *"praetorian not found next to this script"* ]] || false
    [ ! -e "${HOME}/Library/LaunchAgents" ]
}

@test "schedule: status, a plist whose hour or minute isn't a number → said, never guessed" {
    export LAUNCHCTL_CALLS="${T}/launchctl_calls"
    local dir="${HOME}/Library/LaunchAgents" key
    mkdir -p "${dir}"
    for key in Hour Minute; do
        "${BATS_TEST_DIRNAME}/../praetorian-schedule" install --dry-run | sed -n '/^<?xml/,$p' |
            sed "/<key>${key}</{n;s/[0-9][0-9]*/x/;}" >"${dir}/io.github.victor-sys-admin.praetorian.plist"
        run "${BATS_TEST_DIRNAME}/../praetorian-schedule" status
        [[ "${output}" == *"Schedule    : unreadable"* ]] || false
    done
}

# --- Files the shell startup files source --------------------------------------

@test "shell_sourced_files: the ways to source a plain path" {
    cat >"${T}/rc" <<'EOF'
source ~/a1
. "$HOME/a2"
. "${HOME}/a3"   # comment
source "$HOME"/a4
[ -f ~/a5 ] && . ~/a5
if [ -r "/abs/a6" ]; then source '/abs/a6'; fi
[[ -s "$HOME/a7" ]] && \. "$HOME/a7"
source "$HOME/with space/a8"; source ~/with\ space/a9
if test -f x; . ~/a10; end
builtin source ~/a11 || true
{ . ~/a12; }
  (source ~/a13)
source ~/a14;echo
test -f x; and source ~/a15
EOF
    run call 'HOME=/H; shell_sourced_files "${T}/rc"'
    [ "${status}" -eq 0 ]
    local expected
    expected=$(printf '%s\n' /H/a1 /H/a2 /H/a3 /H/a4 /H/a5 /abs/a6 /H/a7 "/H/with space/a8" "/H/with space/a9" \
        /H/a10 /H/a11 /H/a12 /H/a13 /H/a14 /H/a15)
    [ "${output}" = "${expected}" ]
}

@test "shell_sourced_files: comments, variables, commands, patterns, relative paths → left out, nothing run" {
    cat >"${T}/rc" <<'EOF'
# source ~/no1
  # before; source ~/no1
echo hi # source ~/no2
source "$ZDOTDIR/no3"
source $(touch PWNED)/no4
source <(touch PWNED)
source `touch PWNED`/no6
. ./no7
source '~/no8'
source '$HOME/no9'
source ~/.zsh/*.no10
source "~/no11"
source "$HOMEBREW/no12"
resource ~/no13
ls . ~/no14
source ~/"$X"/no15
source "$HOME/unterminated no16
source "$HOME/$(touch PWNED)/no17"
source "$HOME/`touch PWNED`/no18"
source ~/{no19,x}
source ~/no[2]0
source ~/no?1
EOF
    run call 'cd "${T}"; HOME=/H; shell_sourced_files "${T}/rc"; echo "rc=$?"'
    [ "${output}" = "rc=0" ]
    [ ! -e "${T}/PWNED" ]
}

@test "shell_rc_scan: nested files, a loop, each file once; directories, pipes and missing files left out" {
    echo 'source ~/one; source ~/missing; source ~/dir; source ~/pipe; . ~/.zshrc' >"${HOME}/.zshrc"
    echo '. ~/.zshrc; . ~/two' >"${HOME}/one"
    echo 'source ~/one' >"${HOME}/two"
    echo '. ~/one' >"${HOME}/.profile"
    mkdir "${HOME}/dir"
    mkfifo "${HOME}/pipe"
    run call 'shell_rc_scan; for p in "${SHELL_RC_PATHS[@]}"; do home_tilde "${p}"; echo; done'
    [ "${output}" = $'~/.zshrc\n~/.profile\n~/one\n~/two' ]
    # No startup file at all.
    run call 'HOME="${T}"; shell_rc_scan; echo "n=${#SHELL_RC_PATHS[@]}"; shell_rc_refs gh /p; rc_lines_with /x; echo "rc=$?"'
    [ "${output}" = $'n=0\nrc=0' ]
}

@test "shell_rc_scan: a formula's own file isn't read, through a link or a linked directory either" {
    mkdir -p "${T}/brew/Cellar/foo/1/share" "${T}/brew/opt" "${T}/brew/etc"
    echo x >"${T}/brew/Cellar/foo/1/share/foo.zsh"
    ln -s ../Cellar/foo/1 "${T}/brew/opt/foo"
    ln -s ../Cellar/foo/1/share/foo.zsh "${T}/brew/etc/foo.zsh"
    echo x >"${T}/brew/etc/mine.zsh"
    printf 'source %s\n' "${T}/brew/opt/foo/share/foo.zsh" "${T}/brew/etc/foo.zsh" "${T}/brew/etc/mine.zsh" >"${HOME}/.zshrc"
    run call 'shell_rc_scan; printf "%s\n" "${SHELL_RC_PATHS[@]}"'
    [ "${output}" = "${HOME}/.zshrc"$'\n'"${T}/brew/etc/mine.zsh" ]
}

@test "shell_rc_scan: 100 files read, the 101st said in the log" {
    local i script='log_detail() { echo "log: $*"; }; shell_rc_scan; echo "n=${#SHELL_RC_PATHS[@]}"'
    for ((i = 1; i <= 99; i++)); do
        : >"${HOME}/f${i}"
        echo "source ~/f${i}"
    done >"${HOME}/.zshrc"
    run call "${script}"
    [ "${output}" = "n=100" ]
    : >"${HOME}/f100"
    echo "source ~/f100" >>"${HOME}/.zshrc"
    run call "${script}"
    [[ "${output}" == "log: Shell files: more than 100, the others aren't read (${HOME}/f100"*$'\n'"n=100" ]] || false
}
