#!/usr/bin/env bats
#
# --doctor tests (lib/doctor.sh) and formula_external_users. Same fakes
# as the other files (tests/stubs), HOME in a temp directory, a fake
# Homebrew prefix (BREW_PREFIX) and a fake root for the system paths the
# doctor reads (PRAETORIAN_DOCTOR_ROOT). The PATH is reduced to the fakes
# and the system directories that exist: the doctor checks it.
#
# Each @test runs in its own subshell: the exported variables are meant to
# stay local to it. "~" is the text praetorian prints, not a path (SC2088).
# shellcheck disable=SC2030,SC2031,SC2088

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
    unset PIPX_HOME
    export PRAETORIAN_PORT_PREFIX="${BATS_TEST_TMPDIR}/opt"
    export PRAETORIAN_DOCTOR_ROOT="${BATS_TEST_TMPDIR}/root"
    export BREW_PREFIX="${BATS_TEST_TMPDIR}/brew"
    export BREW_CASKROOM="${BREW_PREFIX}/Caskroom"
    mkdir -p "${BREW_PREFIX}/Cellar" "${BREW_PREFIX}/bin" "${BREW_PREFIX}/opt" "${PRAETORIAN_DOCTOR_ROOT}"
    PRAETORIAN="${BATS_TEST_DIRNAME}/../praetorian"
    VENVS="${HOME}/.local/pipx/venvs"
    # Only directories that exist: a missing /sbin in the container would
    # be reported as a dead PATH entry.
    TEST_PATH="${BATS_TEST_DIRNAME}/stubs"
    local d
    for d in /usr/bin /bin /usr/sbin /sbin; do
        [[ -d "${d}" ]] && TEST_PATH+=":${d}"
    done
}

# Installs the fake port in the test's MacPorts prefix.
with_macports() {
    mkdir -p "${PRAETORIAN_PORT_PREFIX}/bin"
    cp "${BATS_TEST_DIRNAME}/stubs/port" "${PRAETORIAN_PORT_PREFIX}/bin/port"
}

# run_doctor [PATH]: praetorian --doctor with the reduced PATH.
run_doctor() {
    PATH="${1:-${TEST_PATH}}" run "${PRAETORIAN}" --doctor
}

# in_praetorian '<bash code>': runs code with praetorian's functions
# loaded (sourcing doesn't run main), reduced PATH.
in_praetorian() {
    PATH="${TEST_PATH}" bash -c "source '${PRAETORIAN}'; $1"
}

# pipx_venv <name> <python link target> <version> [package_or_url]: a
# pipx environment whose bin/python<minor> points to the target.
pipx_venv() {
    local v="${VENVS}/$1" minor=${3%.*}
    mkdir -p "${v}/bin"
    ln -s "$2" "${v}/bin/python${minor}"
    ln -s "python${minor}" "${v}/bin/python3"
    ln -s "python${minor}" "${v}/bin/python"
    printf 'home = %s\ninclude-system-site-packages = false\nversion = %s\nexecutable = %s\n' \
        "${2%/*}" "$3" "$2" >"${v}/pyvenv.cfg"
    printf '{\n    "injected_packages": {\n        "x": {\n            "package_or_url": "injected"\n        }\n    },\n    "main_package": {\n        "package": "%s",\n        "package_or_url": "%s"\n    }\n}\n' \
        "$1" "${4:-$1}" >"${v}/pipx_metadata.json"
}

# An executable file (a Python, a JDK…).
fake_exe() {
    mkdir -p "${1%/*}"
    printf '#!/bin/sh\n' >"$1"
    chmod +x "$1"
}

# fake_pkgutil <CLT version>: a pkgutil answering --pkg-info with that
# version, in a directory of the test put first in TEST_PATH.
fake_pkgutil() {
    local bin="${BATS_TEST_TMPDIR}/fakebin"
    mkdir -p "${bin}"
    printf '#!/bin/sh\necho "package-id: com.apple.pkg.CLTools_Executables"\necho "version: %s"\n' "$1" >"${bin}/pkgutil"
    chmod +x "${bin}/pkgutil"
    TEST_PATH="${bin}:${TEST_PATH}"
}

# --- whole run -------------------------------------------------------------

@test "doctor: clean machine → code 0, no command that changes anything" {
    run_doctor
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"No problem found."* ]] || false
    [[ "${output}" == *"pipx: no environment"* ]] || false
    [[ "${output}" == *"PATH: every entry exists."* ]] || false
    [[ "${output}" == *"Settings: none found naming a Homebrew path that is gone"* ]] || false
    [[ "${output}" == *"MacPorts not found: MacPorts checks skipped."* ]] || false
    run grep -vE '^(--prefix|--caskroom)' "${BREW_CALLS}"
    [ "${status}" -eq 1 ]
    [ ! -s "${SUDO_CALLS}" ]
    # Read-only mode: no lock taken.
    [ ! -e "${HOME}/praetorian/.lock" ]
}

@test "doctor: problems found → code 2, sudo never run" {
    mkdir -p "${PRAETORIAN_DOCTOR_ROOT}/Library/Developer/CommandLineTools/usr/include/c++" \
        "${PRAETORIAN_DOCTOR_ROOT}/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk/usr/include/c++/v1"
    mkdir -p "${BREW_PREFIX}/Cellar/openvpn"
    run_doctor
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"2 problem(s) found. praetorian changed nothing"* ]] || false
    [ ! -s "${SUDO_CALLS}" ]
    [ -d "${BREW_PREFIX}/Cellar/openvpn" ]
}

@test "doctor: notices are counted apart, and only problems change the exit code" {
    : >"${BATS_TEST_TMPDIR}/file"
    run_doctor "${TEST_PATH}:/opt/gone/bin:${BATS_TEST_TMPDIR}/file"
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"• PATH: ${BATS_TEST_TMPDIR}/file isn't a directory (harmless)."* ]] || false
    [[ "${output}" == *"✓ No problem found. 2 notice(s): nothing broken."* ]] || false
    [[ "${output}" != *"PATH: every entry exists."* ]] || false
    mkdir -p "${BREW_PREFIX}/Cellar/openvpn"
    run_doctor "${TEST_PATH}:/opt/gone/bin"
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"! 1 problem(s) found. praetorian changed nothing: what to do is written above. 1 notice(s): nothing broken."* ]] || false
    run_doctor
    [ "${status}" -eq 2 ]
    [[ "${output}" != *"notice(s)"* ]] || false
}

# --- a/b. pipx ---------------------------------------------------------------

@test "doctor pipx: Python gone → pipx reinstall with MacPorts' Python of the same version" {
    fake_exe "${PRAETORIAN_PORT_PREFIX}/bin/python3.14"
    pipx_venv ansible-core "${BREW_PREFIX}/opt/python@3.14/bin/python3.14" 3.14.6
    run_doctor
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"pipx environment ansible-core is broken: its Python (${BREW_PREFIX}/opt/python@3.14/bin/python3.14) no longer exists"* ]] || false
    [[ "${output}" == *"pipx reinstall ansible-core --python ${PRAETORIAN_PORT_PREFIX}/bin/python3.14"* ]] || false
    [[ "${output}" != *"sudo port install"* ]] || false
}

@test "doctor pipx: no MacPorts Python of that version → install it first" {
    with_macports
    pipx_venv poetry "${BREW_PREFIX}/opt/python@3.12/bin/python3.12" 3.12.9
    run_doctor
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"sudo port install python312"* ]] || false
    [[ "${output}" == *"pipx reinstall poetry --python ${PRAETORIAN_PORT_PREFIX}/bin/python3.12"* ]] || false
}

@test "doctor pipx: installed from a local folder that is gone → repair in place" {
    fake_exe "${PRAETORIAN_PORT_PREFIX}/bin/python3.13"
    pipx_venv boilerplates "${BREW_PREFIX}/opt/python@3.13/bin/python3.13" 3.13.11 /tmp/gone.XXXX/boilerplates-0.1.2
    run_doctor
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"Installed from a local folder that no longer exists (/tmp/gone.XXXX/boilerplates-0.1.2)"* ]] || false
    [[ "${output}" == *"ln -sfn ${PRAETORIAN_PORT_PREFIX}/bin/python3.13 ${VENVS}/boilerplates/bin/python3.13"* ]] || false
    [[ "${output}" == *"executable = ${PRAETORIAN_PORT_PREFIX}/bin/python3.13#"* ]] || false
    [[ "${output}" != *"pipx reinstall boilerplates"* ]] || false
}

@test "doctor pipx: working, but on Homebrew's Python → warning with the reinstall command" {
    with_macports
    fake_exe "${BREW_PREFIX}/Cellar/python@3.13/3.13.5/bin/python3.13"
    ln -s ../Cellar/python@3.13/3.13.5 "${BREW_PREFIX}/opt/python@3.13"
    pipx_venv poetry "${BREW_PREFIX}/opt/python@3.13/bin/python3.13" 3.13.5
    run_doctor
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"pipx environment poetry runs on Homebrew's python@3.13: it breaks as soon as that formula is uninstalled."* ]] || false
    [[ "${output}" == *"pipx reinstall poetry --python ${PRAETORIAN_PORT_PREFIX}/bin/python3.13"* ]] || false
}

@test "doctor pipx: on Homebrew's Python, no MacPorts → said, not a problem, nothing to run" {
    fake_exe "${BREW_PREFIX}/Cellar/python@3.13/3.13.5/bin/python3.13"
    ln -s ../Cellar/python@3.13/3.13.5 "${BREW_PREFIX}/opt/python@3.13"
    pipx_venv ansible-core "${BREW_PREFIX}/opt/python@3.13/bin/python3.13" 3.13.5
    pipx_venv poetry "${BREW_PREFIX}/opt/python@3.13/bin/python3.13" 3.13.5
    run_doctor
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"pipx: 2 environment(s) on a Homebrew Python, which praetorian never removes while they use it: ansible-core (python@3.13), poetry (python@3.13)."* ]] || false
    [[ "${output}" == *"pipx: 2 environment(s), all on a working Python."* ]] || false
    [[ "${output}" != *"sudo port"* && "${output}" != *"pipx reinstall"* ]] || false
    # MacPorts' Python of that version is there: somewhere to move to.
    fake_exe "${PRAETORIAN_PORT_PREFIX}/bin/python3.13"
    run_doctor
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"pipx reinstall poetry --python ${PRAETORIAN_PORT_PREFIX}/bin/python3.13"* ]] || false
}

@test "doctor pipx: broken, no MacPorts → repaired with Homebrew's Python, installed first when missing" {
    pipx_venv poetry "${BREW_PREFIX}/Cellar/python@3.12/3.12.1/bin/python3.12" 3.12.1
    pipx_venv local "${BREW_PREFIX}/Cellar/python@3.12/3.12.1/bin/python3.12" 3.12.1 /tmp/gone.XXXX/local
    mkdir -p "${VENVS}/bare"
    local py="${BREW_PREFIX}/opt/python@3.12/bin/python3.12"
    run_doctor
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"pipx environment poetry is broken"*"brew install python@3.12 "*"pipx reinstall poetry --python ${py}"* ]] || false
    [[ "${output}" == *"ln -sfn ${py} ${VENVS}/local/bin/python3.12"* ]] || false
    [[ "${output}" == *"pipx reinstall bare --python <a working Python, e.g. ${BREW_PREFIX}/bin/python3>"* ]] || false
    [[ "${output}" != *"sudo port"* && "${output}" != *"${PRAETORIAN_PORT_PREFIX}"* ]] || false
    # That version is installed: the environment named an older Cellar path.
    fake_exe "${py}"
    run_doctor
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"pipx reinstall poetry --python ${py}"* ]] || false
    [[ "${output}" != *"brew install python"* ]] || false
}

@test "doctor pipx: on MacPorts' Python, PIPX_HOME with a space → fine" {
    export PIPX_HOME="${HOME}/Library/Application Support/pipx"
    VENVS="${PIPX_HOME}/venvs"
    fake_exe "${PRAETORIAN_PORT_PREFIX}/bin/python3.14"
    pipx_venv sherlock "${PRAETORIAN_PORT_PREFIX}/bin/python3.14" 3.14.8
    # Shared libraries on a Python that is gone: pipx rebuilds them itself.
    mkdir -p "${PIPX_HOME}/shared/bin"
    ln -s "${BREW_PREFIX}/opt/python@3.14/bin/python3.14" "${PIPX_HOME}/shared/bin/python3"
    run_doctor
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"pipx: 1 environment(s), all on a working Python outside Homebrew."* ]] || false
    [[ "${output}" == *"pipx rebuilds them by itself"* ]] || false
}

@test "doctor pipx: a hostile environment name is quoted in the printed command" {
    fake_exe "${PRAETORIAN_PORT_PREFIX}/bin/python3.14"
    pipx_venv "x; touch pwned" "${BREW_PREFIX}/opt/python@3.14/bin/python3.14" 3.14.6 x
    run_doctor
    [ "${status}" -eq 2 ]
    [[ "${output}" == *'pipx reinstall x\;\ touch\ pwned --python '* ]] || false
    [[ "${output}" != *"pipx reinstall x; touch"* ]] || false
}

# --- formula_external_users -----------------------------------------------------

@test "formula_external_users: pipx environments of that Python only" {
    fake_exe "${BREW_PREFIX}/Cellar/python@3.13/3.13.5/bin/python3.13"
    ln -s ../Cellar/python@3.13/3.13.5 "${BREW_PREFIX}/opt/python@3.13"
    pipx_venv poetry "${BREW_PREFIX}/opt/python@3.13/bin/python3.13" 3.13.5
    # Created through the Cellar path, broken since.
    pipx_venv ansible-core "${BREW_PREFIX}/Cellar/python@3.14/3.14.6/bin/python3.14" 3.14.6
    fake_exe "${PRAETORIAN_PORT_PREFIX}/bin/python3.13"
    pipx_venv exegol "${PRAETORIAN_PORT_PREFIX}/bin/python3.13" 3.13.16
    run in_praetorian 'formula_external_users python@3.13'
    [ "${status}" -eq 0 ]
    [ "${output}" = "pipx environment poetry (python3.13 from python@3.13)" ]
    run in_praetorian 'formula_external_users python@3.14'
    [ "${output}" = "pipx environment ansible-core (python3.14 from python@3.14)" ]
    run in_praetorian 'formula_external_users wget; echo "rc=$?"'
    [ "${output}" = "rc=0" ]
}

@test "formula_external_users: npm global packages for node, not npm itself" {
    mkdir -p "${BREW_PREFIX}/lib/node_modules/"{npm,corepack,typescript,@angular/cli}
    run in_praetorian 'formula_external_users node'
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"npm global package typescript (in ${BREW_PREFIX}/lib/node_modules, runs on node)"* ]] || false
    [[ "${output}" == *"npm global package @angular/cli"* ]] || false
    [[ "${output}" != *"package npm "* ]] || false
    [[ "${output}" != *"corepack"* ]] || false
}

@test "formula_external_users: npm packages of a nodejs.org node in the prefix aren't node's users" {
    mkdir -p "${BREW_PREFIX}/lib/node_modules/"{npm,typescript}
    fake_exe "${BREW_PREFIX}/bin/node"
    run in_praetorian 'formula_external_users node; echo "rc=$?"'
    [ "${output}" = "rc=0" ]
}

@test "formula_external_users: nothing to look at → empty, code 0 (no pipx, no brew)" {
    run in_praetorian 'formula_external_users python@3.13; echo "rc=$?"'
    [ "${output}" = "rc=0" ]
    PATH="/usr/bin:/bin" run bash -c "source '${PRAETORIAN}'; formula_external_users node; echo \"rc=\$?\""
    [ "${output}" = "rc=0" ]
}

# linked <file> <text>…: a stand-in for a compiled program, the texts
# between null bytes as in a real one (the path of a library it loads is
# written in the file).
linked() {
    local file=$1
    shift
    mkdir -p "$(dirname "${file}")"
    printf '\317\372\355\376\001\000' >"${file}"
    printf '%s\000\002' "$@" >>"${file}"
    chmod +x "${file}"
}

@test "formula_external_users: a program of a version manager that loads a library of the formula" {
    linked "${HOME}/.rbenv/versions/3.4.1/bin/ruby" "${BREW_PREFIX}/opt/gmp/lib/libgmp.10.dylib" /usr/lib/libSystem.B.dylib
    linked "${HOME}/.rbenv/versions/3.4.1/lib/ruby/openssl.bundle" "${BREW_PREFIX}/Cellar/openssl@3/3.6.0/lib/libssl.3.dylib"
    chmod -x "${HOME}/.rbenv/versions/3.4.1/lib/ruby/openssl.bundle"
    run in_praetorian 'formula_external_users gmp'
    [ "${status}" -eq 0 ]
    [ "${output}" = "~/.rbenv/versions/3.4.1/bin/ruby (loads libgmp.10.dylib)" ]
    # By its tap name, and a library that isn't executable, through Cellar.
    run in_praetorian 'formula_external_users homebrew/core/openssl@3'
    [ "${output}" = "~/.rbenv/versions/3.4.1/lib/ruby/openssl.bundle (loads libssl.3.dylib)" ]
    # Names that only start or end alike.
    run in_praetorian 'formula_external_users gm; formula_external_users openssl; formula_external_users mp; echo "rc=$?"'
    [ "${output}" = "rc=0" ]
}

@test "formula_external_users: an alias in opt/ → the formula it points to; a framework" {
    mkdir -p "${BREW_PREFIX}/Cellar/openssl@3/3.6.0"
    ln -s ../Cellar/openssl@3/3.6.0 "${BREW_PREFIX}/opt/openssl"
    linked "${HOME}/.cargo/bin/tool" "${BREW_PREFIX}/opt/openssl/lib/libssl.3.dylib"
    # python@* and node have their own checks (pipx, npm): this one too,
    # without pipx and with a nodejs.org node.
    linked "${HOME}/bin/embed" "${BREW_PREFIX}/opt/python@3.13/Frameworks/Python.framework/Versions/3.13/Python"
    fake_exe "${BREW_PREFIX}/bin/node"
    linked "${HOME}/bin/shell" "${BREW_PREFIX}/opt/node/lib/libnode.141.dylib"
    run in_praetorian 'formula_external_users openssl; echo --; formula_external_users openssl@3; formula_external_users python@3.13; formula_external_users node'
    [ "${output}" = $'--\n~/.cargo/bin/tool (loads libssl.3.dylib)\n~/bin/embed (loads Python.framework)\n~/bin/shell (loads libnode.141.dylib)' ]
}

@test "formula_external_users: a path that isn't a library, a document or a link into Homebrew → no user" {
    linked "${HOME}/.cargo/bin/rustup" "${BREW_PREFIX}/opt/openssl@3/certs" "${BREW_PREFIX}/opt/gmp/"
    linked "${HOME}/.local/share/notes.txt" "${BREW_PREFIX}/opt/gmp/lib/libgmp.10.dylib"
    chmod -x "${HOME}/.local/share/notes.txt"
    linked "${BREW_PREFIX}/Cellar/app/1.0/bin/app" "${BREW_PREFIX}/opt/gmp/lib/libgmp.10.dylib"
    mkdir -p "${HOME}/.local/bin"
    ln -s "${BREW_PREFIX}/Cellar/app/1.0/bin/app" "${HOME}/.local/bin/app"
    # Another prefix, whose name only looks the same.
    linked "${HOME}/.local/bin/other" "${BREW_PREFIX}x/opt/gmp/lib/libgmp.10.dylib"
    run in_praetorian 'formula_external_users openssl@3; formula_external_users gmp; echo "rc=$?"'
    [ "${output}" = "rc=0" ]
}

@test "formula_external_users: a Homebrew installed in ~/.local isn't outside Homebrew" {
    export BREW_PREFIX="${HOME}/.local/homebrew"
    linked "${BREW_PREFIX}/Cellar/app/1.0/bin/app" "${BREW_PREFIX}/opt/gmp/lib/libgmp.10.dylib"
    linked "${HOME}/.local/bin/mine" "${BREW_PREFIX}/opt/gmp/lib/libgmp.10.dylib"
    run in_praetorian 'formula_external_users gmp'
    [ "${output}" = "~/.local/bin/mine (loads libgmp.10.dylib)" ]
}

@test "formula_external_users: 3 programs named, the 4th counted" {
    local lib="${BREW_PREFIX}/opt/gmp/lib/libgmp.10.dylib"
    linked "${HOME}/.local/bin/a" "${lib}" "${BREW_PREFIX}/opt/gmp/lib/libgmpxx.4.dylib"
    linked "${HOME}/.local/bin/b" "${lib}"
    linked "${HOME}/.local/bin/c d" "${lib}"
    run in_praetorian 'formula_external_users gmp'
    [ "$(wc -l <<<"${output}" | tr -d ' ')" -eq 3 ]
    [[ "${output}" == *"~/.local/bin/c d (loads libgmp.10.dylib)" ]] || false
    linked "${HOME}/.local/bin/e" "${lib}"
    run in_praetorian 'formula_external_users gmp'
    [[ "${output}" == *$'\n1 more program(s) that load its libraries' ]] || false
}

@test "formula_external_users: libraries without the executable bit, in a directory that is a link; a file over 500 MB left out" {
    local lib="${BREW_PREFIX}/opt/gmp/lib/libgmp.10.dylib" e
    mkdir -p "${HOME}/.pyenv"
    ln -s "${BATS_TEST_TMPDIR}/elsewhere" "${HOME}/.pyenv/versions"
    for e in dylib so node; do
        linked "${BATS_TEST_TMPDIR}/elsewhere/3.13/ext.${e}" "${lib}"
        chmod -x "${BATS_TEST_TMPDIR}/elsewhere/3.13/ext.${e}"
    done
    # Sparse: 501 MB long, a few bytes on the disk.
    linked "${HOME}/bin/huge" "${lib}"
    dd if=/dev/zero of="${HOME}/bin/huge" bs=1 count=1 seek=525336576 conv=notrunc 2>/dev/null
    run in_praetorian 'formula_external_users gmp'
    [ "${output}" = $'~/.pyenv/versions/3.13/ext.dylib (loads libgmp.10.dylib)\n~/.pyenv/versions/3.13/ext.node (loads libgmp.10.dylib)\n~/.pyenv/versions/3.13/ext.so (loads libgmp.10.dylib)' ]
}

@test "formula_external_users: a prefix with characters special to grep" {
    export BREW_PREFIX="${BATS_TEST_TMPDIR}/c++ (old) [1]"
    linked "${HOME}/bin/a" "${BREW_PREFIX}/opt/gmp/lib/libgmp.10.dylib"
    run in_praetorian 'formula_external_users gmp'
    [ "${output}" = "~/bin/a (loads libgmp.10.dylib)" ]
}

@test "external_link_dirs: each place a program is looked for" {
    local d n=0 want=""
    for d in .local/share/mise/installs .rbenv/versions .rubies .rvm/rubies .rvm/gems .gem \
        .pyenv/versions .nodenv/versions .nvm/versions .asdf/installs .plenv/versions \
        .phpenv/versions perl5 .luarocks .opam .cabal/bin .cargo/bin go/bin bin \
        "Library/Application Support/pipx/venvs"; do
        n=$((n + 1))
        linked "${HOME}/${d}/x/prog" "${BREW_PREFIX}/opt/lib${n}/lib/lib${n}.dylib"
        want+="~/${d}/x/prog (loads lib${n}.dylib)"$'\n'
    done
    run in_praetorian "for i in \$(seq 1 ${n}); do formula_external_users \"lib\${i}\"; done"
    [ "${output}" = "${want%$'\n'}" ]
}

@test "formula_external_users: a program in /usr/local/bin or sbin; Homebrew's own links there aren't users" {
    # As on an Intel Mac: /usr/local is Homebrew's prefix.
    export BREW_PREFIX="${PRAETORIAN_DOCTOR_ROOT}/usr/local"
    local lib="${BREW_PREFIX}/opt/gmp/lib/libgmp.10.dylib"
    linked "${BREW_PREFIX}/Cellar/app/1.0/bin/app" "${lib}"
    mkdir -p "${BREW_PREFIX}/bin"
    ln -s ../Cellar/app/1.0/bin/app "${BREW_PREFIX}/bin/app"
    run in_praetorian 'formula_external_users gmp; echo "rc=$?"'
    [ "${output}" = "rc=0" ]
    linked "${BREW_PREFIX}/bin/mine" "${lib}"
    linked "${BREW_PREFIX}/sbin/myd" "${lib}"
    run in_praetorian 'formula_external_users gmp'
    [ "${output}" = "${BREW_PREFIX}/bin/mine (loads libgmp.10.dylib)"$'\n'"${BREW_PREFIX}/sbin/myd (loads libgmp.10.dylib)" ]
}

@test "external_links_scan: searched once per session" {
    linked "${HOME}/bin/a" "${BREW_PREFIX}/opt/gmp/lib/libgmp.10.dylib"
    # shellcheck disable=SC2016  # expanded by the inner bash
    run in_praetorian 'external_links_scan; cp "${HOME}/bin/a" "${HOME}/bin/later"; external_links_scan; formula_external_users gmp'
    [ "${output}" = "~/bin/a (loads libgmp.10.dylib)" ]
}

# --- keep_external_formulae ------------------------------------------------------

# poetry_on_homebrew_python: a pipx environment on Homebrew's python@3.13,
# and the log directory a session creates before anything else.
poetry_on_homebrew_python() {
    mkdir -p "${HOME}/praetorian/logs"
    fake_exe "${BREW_PREFIX}/Cellar/python@3.13/3.13.5/bin/python3.13"
    ln -s ../Cellar/python@3.13/3.13.5 "${BREW_PREFIX}/opt/python@3.13"
    pipx_venv poetry "${BREW_PREFIX}/opt/python@3.13/bin/python3.13" 3.13.5
}

@test "keep_external_formulae: a Python pipx uses is listed after the value already set, with why" {
    poetry_on_homebrew_python
    # Installed, but nothing outside Homebrew uses it.
    mkdir -p "${BREW_PREFIX}/Cellar/python@3.12/3.12.9"
    export HOMEBREW_NO_CLEANUP_FORMULAE=wget
    # shellcheck disable=SC2016  # expanded by the inner bash
    run in_praetorian 'keep_external_formulae; keep_external_formulae >/dev/null; echo "keep=${HOMEBREW_NO_CLEANUP_FORMULAE}"'
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"python@3.13 stays in Homebrew"*"pipx environment poetry"* ]] || false
    [[ "${output}" == *"keep=wget,python@3.13" ]] || false
}

@test "keep_external_formulae: a library a program loads is listed, once its formula is installed" {
    mkdir -p "${HOME}/praetorian/logs" "${BREW_PREFIX}/Cellar/gmp/6.3.0"
    linked "${HOME}/.rbenv/versions/3.4.1/bin/ruby" "${BREW_PREFIX}/opt/gmp/lib/libgmp.10.dylib" \
        "${BREW_PREFIX}/opt/libyaml/lib/libyaml-0.2.dylib"
    unset HOMEBREW_NO_CLEANUP_FORMULAE
    # shellcheck disable=SC2016  # expanded by the inner bash
    run in_praetorian 'keep_external_formulae; echo "keep=${HOMEBREW_NO_CLEANUP_FORMULAE:-}"'
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"gmp stays in Homebrew"*"~/.rbenv/versions/3.4.1/bin/ruby (loads libgmp.10.dylib)"* ]] || false
    [[ "${output}" == *"keep=gmp" ]] || false
}

@test "keep_external_formulae: installed on request → never autoremoved, not listed" {
    poetry_on_homebrew_python
    export BREW_ON_REQUEST="python@3.13"
    unset HOMEBREW_NO_CLEANUP_FORMULAE
    # shellcheck disable=SC2016  # expanded by the inner bash
    run in_praetorian 'keep_external_formulae; echo "keep=${HOMEBREW_NO_CLEANUP_FORMULAE:-}"'
    [ "${output}" = "keep=" ]
}

@test "keep_external_formulae: a brew.env that sets the variable without the formula → warning" {
    poetry_on_homebrew_python
    unset XDG_CONFIG_HOME
    mkdir -p "${HOME}/.homebrew"
    echo "HOMEBREW_NO_CLEANUP_FORMULAE=wget" >"${HOME}/.homebrew/brew.env"
    run in_praetorian keep_external_formulae
    [[ "${output}" == *"add python@3.13 to that line"* ]] || false
    echo "HOMEBREW_NO_CLEANUP_FORMULAE=wget,python@3.13" >"${HOME}/.homebrew/brew.env"
    run in_praetorian keep_external_formulae
    [[ "${output}" != *"to that line"* ]] || false
}

# --- c. ownership ------------------------------------------------------------

@test "doctor ownership: only what brew manages is checked (Cellar, opt, brew's links)" {
    fake_exe "${BREW_PREFIX}/Cellar/wget/1.25/bin/wget"
    ln -s ../Cellar/wget/1.25/bin/wget "${BREW_PREFIX}/bin/wget"
    fake_exe "${BREW_PREFIX}/bin/firebase"
    fake_exe "${BREW_PREFIX}/lib/vendor_sdk.so"
    fake_exe "${BREW_PREFIX}/podman/bin/podman"
    # As if all of it belonged to someone else (the fake id answers 4242).
    # shellcheck disable=SC2016  # expanded by the bash of in_praetorian
    run in_praetorian 'export FAKE_UID=4242; doctor_brew_ownership "${BREW_PREFIX}"; echo "problems=${DOCTOR_PROBLEMS}"'
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"sudo chown -R "*" ${BREW_PREFIX}/Cellar"* ]] || false
    [[ "${output}" == *"sudo chown -R "*" ${BREW_PREFIX}/bin/wget"* ]] || false
    [[ "${output}" != *"firebase"* ]] || false
    [[ "${output}" != *"vendor_sdk"* ]] || false
    [[ "${output}" != *"podman"* ]] || false
    # Cellar, opt, bin/wget
    [[ "${output}" == *"problems=3"* ]] || false
}

@test "doctor ownership: a link you can't read (brew cleanup stops on it) → sudo chmod -h, whatever its target" {
    fake_exe "${PRAETORIAN_DOCTOR_ROOT}/Applications/Tool.app/Contents/MacOS/tool"
    ln -s "${PRAETORIAN_DOCTOR_ROOT}/Applications/Tool.app/Contents/MacOS/tool" "${BREW_PREFIX}/bin/tool"
    fake_exe "${BREW_PREFIX}/bin/firebase"
    # A root-only link (mode 0700): readlink is refused. Faked, so the
    # test runs anywhere and without root.
    local bin="${BATS_TEST_TMPDIR}/fakebin" real
    real=$(command -v readlink)
    mkdir -p "${bin}"
    # shellcheck disable=SC2016  # $1 and $@ belong to the fake readlink
    printf '#!/bin/sh\n[ "$1" = "%s" ] && { echo "readlink: Permission denied" >&2; exit 1; }\nexec %s "$@"\n' \
        "${BREW_PREFIX}/bin/tool" "${real}" >"${bin}/readlink"
    chmod +x "${bin}/readlink"
    TEST_PATH="${bin}:${TEST_PATH}"
    # shellcheck disable=SC2016  # expanded by the bash of in_praetorian
    run in_praetorian 'export FAKE_UID=4242; doctor_brew_ownership "${BREW_PREFIX}"'
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"sudo chmod -h 755 ${BREW_PREFIX}/bin/tool"* ]] || false
    [[ "${output}" != *"ls -la ${BREW_PREFIX}/bin/tool "* ]] || false
    [[ "${output}" != *"firebase"* ]] || false
}

@test "doctor ownership: everything yours → nothing reported" {
    fake_exe "${BREW_PREFIX}/Cellar/wget/1.25/bin/wget"
    mkdir -p "${BREW_PREFIX}/lib/python3.13/site-packages/foo/__pycache__"
    run_doctor
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"Homebrew prefix: everything brew manages belongs to you."* ]] || false
}

@test "doctor ownership: a root-owned __pycache__ in site-packages → sudo rm -rf of the directory" {
    local cache="${BREW_PREFIX}/lib/python3.13/site-packages/foo/__pycache__"
    mkdir -p "${cache}"
    # A file that isn't ours without being root: a hard link to a
    # root-owned file (macOS allows it, Linux usually doesn't).
    ln /etc/hosts "${cache}/foo.cpython-313.pyc" 2>/dev/null || skip "can't link a root-owned file here"
    [ "$(find "${cache}/foo.cpython-313.pyc" -user 0 | wc -l)" -eq 1 ] || skip "/etc/hosts doesn't belong to root"
    run_doctor
    [ "${status}" -eq 2 ]
    # "|| false": this test only runs on macOS, under bash 3.2, where a
    # failing [[ ]] that isn't the last command doesn't fail the test.
    [[ "${output}" == *"1 path(s) in ${BREW_PREFIX} don't belong to you"* ]] || false
    [[ "${output}" == *"sudo rm -rf ${cache}   (Python bytecode cache"* ]] || false
    [ ! -s "${SUDO_CALLS}" ]
}

@test "doctor ownership: an unreadable directory under the prefix doesn't stop the run" {
    [[ "$(id -u)" -ne 0 ]] || skip "root reads everything"
    mkdir -p "${BREW_PREFIX}/share/locked/sub" "${BREW_PREFIX}/Cellar/wget/1.25/locked"
    chmod 000 "${BREW_PREFIX}/share/locked" "${BREW_PREFIX}/Cellar/wget/1.25/locked"
    run_doctor
    chmod 755 "${BREW_PREFIX}/share/locked" "${BREW_PREFIX}/Cellar/wget/1.25/locked"
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"Homebrew prefix: everything brew manages belongs to you."* ]] || false
    [[ "${output}" == *"No problem found."* ]] || false
    [[ "${output}" != *"unexpected"* ]] || false
}

@test "doctor ownership: a file name with a newline can't forge a command line" {
    local d="${BREW_PREFIX}/Cellar/foo/1.0"
    mkdir -p "${d}"
    ln /etc/hosts "${d}/x"$'\n'"sudo rm -rf ~" 2>/dev/null || skip "can't link a root-owned file here"
    # One line per file found (the name itself holds a newline).
    [ "$(find "${d}" -type f -user 0 -exec echo found \; | wc -l)" -eq 1 ] || skip "/etc/hosts doesn't belong to root"
    run_doctor
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"1 path(s) in ${BREW_PREFIX} don't belong to you"* ]] || false
    [[ "${output}" == *"ls -la ${d}/\$'x\\nsudo rm -rf ~'"* || "${output}" == *"ls -la \$'${d}/x\\nsudo rm -rf ~'"* ]] || false
    run grep -c '^sudo rm -rf ~' <<<"${output}"
    [ "${output}" -eq 0 ]
}

# --- d. PATH -------------------------------------------------------------------

@test "doctor PATH: missing directory → the shell file and line" {
    # shellcheck disable=SC2016  # a literal $PATH, as in a real ~/.zshrc
    printf '# export PATH="/opt/openjdk@17/bin:$PATH"\nexport PATH="/opt/openjdk@17/bin:$PATH"\n' >"${HOME}/.zshrc"
    run_doctor "${TEST_PATH}:/opt/openjdk@17/bin"
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"• PATH: /opt/openjdk@17/bin doesn't exist (harmless)."* ]] || false
    [[ "${output}" == *"Remove it from: ~/.zshrc:2"* ]] || false
    [[ "${output}" != *"~/.zshrc:1"* ]] || false
}

@test "doctor PATH: missing directory set in a file the startup files source → that file and line" {
    mkdir -p "${HOME}/.zsh"
    echo 'source ~/.zsh/dev.zshrc' >"${HOME}/.zshrc"
    # shellcheck disable=SC2016  # a literal $PATH
    printf '\n# /opt/gone/sbin\nexport PATH="/opt/gone/sbin:$PATH"\n' >"${HOME}/.zsh/dev.zshrc"
    echo "export PATH=\"${BREW_PREFIX}/opt/mysql-client/bin:\$PATH\"" >>"${HOME}/.zsh/dev.zshrc"
    run_doctor "${TEST_PATH}:/opt/gone/sbin:${BREW_PREFIX}/opt/mysql-client/bin:/opt/nowhere/bin:${BREW_PREFIX}/opt/other/bin"
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"PATH: /opt/gone/sbin doesn't exist (harmless)."$'\n'*"Remove it from: ~/.zsh/dev.zshrc:3"$'\n'* ]] || false
    [[ "${output}" == *"the formula mysql-client, which isn't installed."$'\n'*"Remove it from: ~/.zsh/dev.zshrc:4"$'\n'* ]] || false
    [[ "${output}" == *"Not found in your shell startup files, in the files they source with a plain path, nor in /etc/paths.d."* ]] || false
    [[ "${output}" == *"Not found in your shell startup files, nor in the files they source with a plain path."* ]] || false
}

@test "doctor PATH: entries macOS adds itself aren't reported" {
    mkdir -p "${PRAETORIAN_DOCTOR_ROOT}/etc/paths.d"
    echo "/pkg/env/global/bin" >"${PRAETORIAN_DOCTOR_ROOT}/etc/paths.d/10-pmk-global"
    run_doctor "${TEST_PATH}:/pkg/env/global/bin:/var/run/com.apple.gone/bin:/System/Cryptexes/Gone/bin"
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"PATH: every entry exists."* ]] || false
    # Only that directory of /pkg.
    run_doctor "${TEST_PATH}:/pkg/env/global/bin/gone"
    [[ "${output}" == *"PATH: /pkg/env/global/bin/gone doesn't exist"* ]] || false
}

@test "doctor PATH: missing directory found in /etc/paths.d" {
    mkdir -p "${PRAETORIAN_DOCTOR_ROOT}/etc/paths.d"
    echo "/Applications/Gone.app/Contents/MacOS" >"${PRAETORIAN_DOCTOR_ROOT}/etc/paths.d/Gone"
    run_doctor "${TEST_PATH}:/Applications/Gone.app/Contents/MacOS"
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"Remove it from: ${PRAETORIAN_DOCTOR_ROOT}/etc/paths.d/Gone:1"* ]] || false
}

@test "doctor PATH: opt/<formula> of an uninstalled, migrated formula → MacPorts hint" {
    mkdir -p "${HOME}/praetorian"
    printf 'mysql-client\tmysql8\t1792236972\n' >"${HOME}/praetorian/migrated.tsv"
    echo "export PATH=\"${BREW_PREFIX}/opt/mysql-client/bin:\$PATH\"" >"${HOME}/.zprofile"
    run_doctor "${TEST_PATH}:${BREW_PREFIX}/opt/mysql-client/bin"
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"PATH: ${BREW_PREFIX}/opt/mysql-client/bin belongs to the formula mysql-client, which isn't installed."* ]] || false
    [[ "${output}" == *"Remove it from: ~/.zprofile:1"* ]] || false
    [[ "${output}" == *"mysql-client was migrated to MacPorts (mysql8)"* ]] || false
}

@test "doctor PATH: formula names are compared as text, not as regular expressions" {
    mkdir -p "${HOME}/praetorian"
    printf 'python@3x12\twrong\t1\nsomeone/tap/libxml++\tlibxmlxx2\t2\npython@3.12\tpython312\t3\n' >"${HOME}/praetorian/migrated.tsv"
    run_doctor "${TEST_PATH}:${BREW_PREFIX}/opt/libxml++/bin:${BREW_PREFIX}/opt/python@3.12/bin"
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"libxml++ was migrated to MacPorts (libxmlxx2)"* ]] || false
    [[ "${output}" == *"python@3.12 was migrated to MacPorts (python312)"* ]] || false
    [[ "${output}" != *"(wrong)"* ]] || false
}

@test "doctor PATH: installed formula whose opt link is missing → brew link, not \"isn't installed\"" {
    mkdir -p "${BREW_PREFIX}/Cellar/python@3.14/3.14.7/libexec/bin"
    echo "export PATH=\"${BREW_PREFIX}/opt/python@3.14/libexec/bin:\$PATH\"" >"${HOME}/.zprofile"
    run_doctor "${TEST_PATH}:${BREW_PREFIX}/opt/python@3.14/libexec/bin"
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"the formula python@3.14 is installed, but its link ${BREW_PREFIX}/opt/python@3.14 is missing."* ]] || false
    [[ "${output}" == *"brew link python@3.14"* ]] || false
    [[ "${output}" != *"isn't installed"* ]] || false
    [[ "${output}" != *"Remove it from"* ]] || false
}

@test "doctor PATH: opt link missing, formula already linked → brew unlink then brew link" {
    mkdir -p "${BREW_PREFIX}/Cellar/python@3.14/3.14.7/libexec/bin" "${BREW_PREFIX}/var/homebrew/linked"
    ln -s ../../../Cellar/python@3.14/3.14.7 "${BREW_PREFIX}/var/homebrew/linked/python@3.14"
    run_doctor "${TEST_PATH}:${BREW_PREFIX}/opt/python@3.14/libexec/bin"
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"brew unlink python@3.14 && brew link python@3.14"* ]] || false
}

@test "doctor PATH: an installed formula's opt directory is fine" {
    mkdir -p "${BREW_PREFIX}/Cellar/libpcap/1.10/bin"
    ln -s ../Cellar/libpcap/1.10 "${BREW_PREFIX}/opt/libpcap"
    run_doctor "${TEST_PATH}:${BREW_PREFIX}/opt/libpcap/bin"
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"PATH: every entry exists."* ]] || false
}

# --- e. Java -------------------------------------------------------------------

@test "doctor Java: broken JDK link → sudo rm, a working one is left alone" {
    local jvm="${PRAETORIAN_DOCTOR_ROOT}/Library/Java/JavaVirtualMachines"
    mkdir -p "${jvm}" "${BATS_TEST_TMPDIR}/jdk17"
    ln -s "${BATS_TEST_TMPDIR}/jdk17" "${jvm}/openjdk17.jdk"
    ln -s "${BREW_PREFIX}/opt/openjdk@21/libexec/openjdk.jdk" "${jvm}/openjdk-21.jdk"
    run_doctor
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"sudo rm ${jvm}/openjdk-21.jdk"* ]] || false
    [[ "${output}" != *"openjdk17.jdk"* ]] || false
}

# --- f. empty Cellar directories --------------------------------------------------

@test "doctor Cellar: empty formula directory → rmdir, a real one is left alone" {
    mkdir -p "${BREW_PREFIX}/Cellar/openvpn" "${BREW_PREFIX}/Cellar/wget/1.25"
    run_doctor
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"rmdir ${BREW_PREFIX}/Cellar/openvpn"* ]] || false
    [[ "${output}" != *"Cellar/wget"* ]] || false
}

# --- g. npm ------------------------------------------------------------------------

@test "doctor npm: global packages without node → rm commands" {
    mkdir -p "${BREW_PREFIX}/lib/node_modules/"{npm,typescript/bin}
    ln -s ../lib/node_modules/typescript/bin/tsc "${BREW_PREFIX}/bin/tsc"
    run_doctor
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"npm: 2 global package(s)"*"but no node formula"* ]] || false
    [[ "${output}" == *"rm -rf ${BREW_PREFIX}/lib/node_modules/npm ${BREW_PREFIX}/lib/node_modules/typescript"* ]] || false
    [[ "${output}" == *"rm ${BREW_PREFIX}/bin/tsc"* ]] || false
    [[ "${output}" == *"npm install -g typescript"* ]] || false
    [ -d "${BREW_PREFIX}/lib/node_modules/typescript" ]
}

@test "doctor npm: hostile package names are quoted in the printed commands" {
    mkdir -p "${BREW_PREFIX}/lib/node_modules/a;b c"
    run_doctor
    [ "${status}" -eq 2 ]
    [[ "${output}" == *'npm install -g a\;b\ c'* ]] || false
    [[ "${output}" == *'rm -rf '"${BREW_PREFIX}"'/lib/node_modules/a\;b\ c'* ]] || false
}

@test "doctor npm: an empty @scope directory is no package and doesn't stop the run" {
    mkdir -p "${BREW_PREFIX}/lib/node_modules/@empty"
    # shellcheck disable=SC2016  # expanded by the bash of in_praetorian
    run in_praetorian 'npm_global_packages "${BREW_PREFIX}"; echo "rc=$?"'
    [ "${output}" = "rc=0" ]
    run_doctor
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"npm: no global package in"* ]] || false
}

@test "doctor npm: a nodejs.org node in the prefix (Intel's /usr/local) → its packages are left alone" {
    mkdir -p "${BREW_PREFIX}/lib/node_modules/npm/bin" "${BREW_PREFIX}/lib/node_modules/typescript"
    fake_exe "${BREW_PREFIX}/bin/node"
    ln -s ../lib/node_modules/npm/bin/npm-cli.js "${BREW_PREFIX}/bin/npm"
    run_doctor
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"belong to ${BREW_PREFIX}/bin/node (not Homebrew's node): left alone."* ]] || false
    [[ "${output}" != *"rm -rf"* ]] || false
    [[ "${output}" != *"rm ${BREW_PREFIX}/bin/npm"* ]] || false
}

@test "doctor npm: Homebrew's node link gone, another node in the PATH runs them → reported, no rm" {
    mkdir -p "${BREW_PREFIX}/lib/node_modules/typescript"
    ln -s ../Cellar/node/24.1/bin/node "${BREW_PREFIX}/bin/node"
    fake_exe "${BATS_TEST_TMPDIR}/othernode/node"
    run_doctor "${TEST_PATH}:${BATS_TEST_TMPDIR}/othernode"
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"their commands run on ${BATS_TEST_TMPDIR}/othernode/node: left alone."* ]] || false
    [[ "${output}" != *"rm -rf"* ]] || false
}

@test "doctor npm: node installed → fine" {
    mkdir -p "${BREW_PREFIX}/lib/node_modules/typescript" "${BREW_PREFIX}/Cellar/node/24.1"
    run_doctor
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"have their node formula"* ]] || false
}

# --- h. migrated ports not requested ------------------------------------------------

@test "doctor MacPorts: migrated port marked as a dependency → sudo port setrequested" {
    with_macports
    mkdir -p "${HOME}/praetorian"
    printf 'go\tgo\t1\nstep\tstep-cli,step-ca\t2\nwget\twget\t3\n' >"${HOME}/praetorian/migrated.tsv"
    export PORT_REQUESTED="wget step-cli" PORT_INSTALLED="go wget step-cli step-ca"
    run_doctor
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"2 migrated port(s) marked as a dependency only"* ]] || false
    [[ "${output}" == *"sudo port setrequested go step-ca"* ]] || false
    [ ! -s "${SUDO_CALLS}" ]
    run grep -c setrequested "${PORT_CALLS}"
    [ "${output}" -eq 0 ]
}

@test "doctor MacPorts: hostile port names in migrated.tsv are quoted" {
    with_macports
    mkdir -p "${HOME}/praetorian"
    printf 'go\tgo;id\t1\n' >"${HOME}/praetorian/migrated.tsv"
    export PORT_REQUESTED="" PORT_INSTALLED=""
    run_doctor
    [ "${status}" -eq 2 ]
    [[ "${output}" == *'sudo port install go\;id '* ]] || false
}

@test "doctor MacPorts: migrated ports requested → fine; one gone → reported" {
    with_macports
    mkdir -p "${HOME}/praetorian"
    printf 'go\tgo\t1\n' >"${HOME}/praetorian/migrated.tsv"
    export PORT_REQUESTED="go"
    run_doctor
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"the 1 migrated port(s) are installed and marked as requested"* ]] || false
    export PORT_REQUESTED="" PORT_INSTALLED=""
    run_doctor
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"sudo port install go"* ]] || false
}

# --- i. untrusted taps ------------------------------------------------------------

@test "doctor casks: refused by Homebrew (untrusted tap) → brew trust / untap commands" {
    mkdir -p "${BREW_CASKROOM}/foo/.metadata" "${BREW_CASKROOM}/bar/.metadata"
    echo '{ "source": { "tap": "someone/tools", "version": "1.0" } }' >"${BREW_CASKROOM}/foo/.metadata/INSTALL_RECEIPT.json"
    echo '{ "source": { "tap": "homebrew/cask", "version": "2.0" } }' >"${BREW_CASKROOM}/bar/.metadata/INSTALL_RECEIPT.json"
    export BREW_INFO_CASK_RC=1
    export BREW_INFO_CASK_OUTPUT="Error: Refusing to load cask someone/tools/foo from untrusted tap someone/tools."
    run_doctor
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"brew trust --cask someone/tools/foo"* ]] || false
    [[ "${output}" == *"brew uninstall --cask someone/tools/foo && brew untap someone/tools"* ]] || false
    grep -qx 'info --cask someone/tools/foo' "${BREW_CALLS}"
    # Official casks aren't asked about; nothing is trusted or removed.
    run grep -E '^(info --cask .*bar|trust|untap|uninstall)' "${BREW_CALLS}"
    [ "${status}" -eq 1 ]
}

@test "doctor casks: a hostile tap name from a receipt is quoted" {
    mkdir -p "${BREW_CASKROOM}/foo/.metadata"
    echo '{ "source": { "tap": "evil/x;touch pwned" } }' >"${BREW_CASKROOM}/foo/.metadata/INSTALL_RECEIPT.json"
    export BREW_INFO_CASK_RC=1 BREW_INFO_CASK_OUTPUT="Error: Refusing to load cask from untrusted tap."
    run_doctor
    [ "${status}" -eq 2 ]
    [[ "${output}" == *'brew trust --cask evil/x\;touch\ pwned/foo'* ]] || false
    [[ "${output}" == *'brew untap evil/x\;touch\ pwned'* ]] || false
}

@test "doctor casks: a cask without an install receipt doesn't stop the run" {
    mkdir -p "${BREW_CASKROOM}/old"
    run_doctor
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"too old to tell, not checked"* ]] || false
}

@test "doctor casks: third-party tap that loads → fine" {
    mkdir -p "${BREW_CASKROOM}/foo/.metadata"
    echo '{ "source": { "tap": "someone/tools" } }' >"${BREW_CASKROOM}/foo/.metadata/INSTALL_RECEIPT.json"
    export BREW_INFO_CASK_OUTPUT="==> someone/tools/foo: 1.0"
    run_doctor
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"Casks: 1 from a third-party tap, none refused by Homebrew."* ]] || false
}

# --- j. Command Line Tools ---------------------------------------------------------

@test "doctor CLT: C++ headers with no newer ones in the SDK, old CLT → in use, not flagged" {
    local dir="${PRAETORIAN_DOCTOR_ROOT}/Library/Developer/CommandLineTools/usr/include/c++"
    mkdir -p "${dir}/v1" "${PRAETORIAN_DOCTOR_ROOT}/Library/Developer/CommandLineTools/SDKs/MacOSX14.sdk/usr/include"
    run_doctor
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"are the ones in use"* ]] || false
    fake_pkgutil 15.3.0.0.1.1708646388
    run_doctor
    [ "${status}" -eq 0 ]
    [[ "${output}" != *"sudo rm -rf ${dir}"* ]] || false
}

@test "doctor CLT: stale C++ headers (CLT 16 or later) → sudo rm -rf" {
    local dir="${PRAETORIAN_DOCTOR_ROOT}/Library/Developer/CommandLineTools/usr/include/c++"
    mkdir -p "${dir}/v1"
    fake_pkgutil 16.0.0.0.1.1724870825
    run_doctor
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"Command Line Tools 16 keep them in the SDK"* ]] || false
    [[ "${output}" == *"sudo rm -rf ${dir}"* ]] || false
    [ -d "${dir}/v1" ]
}

@test "doctor CLT: stale C++ headers (the SDK has its own) → sudo rm -rf" {
    local dir="${PRAETORIAN_DOCTOR_ROOT}/Library/Developer/CommandLineTools/usr/include/c++"
    mkdir -p "${dir}/v1" "${PRAETORIAN_DOCTOR_ROOT}/Library/Developer/CommandLineTools/SDKs/MacOSX15.sdk/usr/include/c++/v1"
    run_doctor
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"the SDK has its own (MacOSX15.sdk)"* ]] || false
    [[ "${output}" == *"sudo rm -rf ${dir}"* ]] || false
}

# --- tools missing -------------------------------------------------------------

@test "doctor: MacPorts only (no Homebrew) → Homebrew checks skipped" {
    if [[ -x /usr/local/bin/brew || -x /opt/homebrew/bin/brew ]]; then
        skip "a real Homebrew is installed on this machine"
    fi
    with_macports
    local stubs="${BATS_TEST_TMPDIR}/stubs_nobrew" f
    mkdir -p "${stubs}"
    for f in "${BATS_TEST_DIRNAME}"/stubs/*; do
        [[ "${f##*/}" == brew ]] || cp "${f}" "${stubs}/"
    done
    run_doctor "${TEST_PATH/"${BATS_TEST_DIRNAME}/stubs"/${stubs}}"
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"Homebrew not found: Homebrew checks skipped."* ]] || false
    [ ! -s "${BREW_CALLS}" ]
}

# --- Settings that name a Homebrew path that is gone ----------------------------

@test "doctor: settings naming a Homebrew path that is gone → reported with the MacPorts path; a working one is left alone" {
    local app="${HOME}/Library/Application Support/TeXEditor"
    mkdir -p "${app}" "${BREW_PREFIX}/Cellar/git/2.50/bin" "${PRAETORIAN_PORT_PREFIX}/bin"
    : >"${BREW_PREFIX}/Cellar/git/2.50/bin/git"
    ln -s ../Cellar/git/2.50/bin/git "${BREW_PREFIX}/bin/git"
    : >"${PRAETORIAN_PORT_PREFIX}/bin/gh"
    : >"${PRAETORIAN_PORT_PREFIX}/bin/gs"
    printf '[credential]\n\thelper = !%s/bin/gh auth git-credential\n' "${BREW_PREFIX}" >"${HOME}/.gitconfig"
    printf '{"gs": "%s/bin/gs", "python": "%s/opt/python@3.12/bin/python3", "git": "%s/bin/git"}\n' \
        "${BREW_PREFIX}" "${BREW_PREFIX}" "${BREW_PREFIX}" >"${app}/settings.json"
    run_doctor
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"3 setting(s) name a Homebrew path that no longer exists"* ]] || false
    [[ "${output}" == *"~/.gitconfig:2: ${BREW_PREFIX}/bin/gh   → ${PRAETORIAN_PORT_PREFIX}/bin/gh"* ]] || false
    [[ "${output}" == *"TeXEditor/settings.json:1: ${BREW_PREFIX}/bin/gs   → ${PRAETORIAN_PORT_PREFIX}/bin/gs"* ]] || false
    [[ "${output}" == *"TeXEditor/settings.json:1: ${BREW_PREFIX}/opt/python@3.12"$'\n'* ]] || false
    [[ "${output}" != *"${BREW_PREFIX}/bin/git"* ]] || false
    # Read-only: the files are untouched.
    grep -q "${BREW_PREFIX}/bin/gh" "${HOME}/.gitconfig"
}

@test "doctor: a missing command in <prefix>/bin MacPorts doesn't have → not counted (maybe not Homebrew's), logged" {
    printf 'tool = %s/bin/vendor-tool\n' "${BREW_PREFIX}" >"${HOME}/.toolrc"
    run_doctor
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"Settings: none found naming a Homebrew path that is gone"* ]] || false
    [[ "${output}" == *"1 more setting(s) name a path in ${BREW_PREFIX}/bin that doesn't exist, maybe not Homebrew's"* ]] || false
    grep -q "not known to be Homebrew's): ~/.toolrc:1: ${BREW_PREFIX}/bin/vendor-tool" "${HOME}"/praetorian/logs/praetorian_*.log
}

@test "doctor: the crontab and a binary plist are read too" {
    mkdir -p "${HOME}/Library/Preferences" "${PRAETORIAN_PORT_PREFIX}/bin"
    : >"${PRAETORIAN_PORT_PREFIX}/bin/ps2pdf"
    : >"${PRAETORIAN_PORT_PREFIX}/bin/gh"
    printf 'bplist00\321\001\002TpathO\020%s/bin/ps2pdf\000\010\013' "${BREW_PREFIX}" >"${HOME}/Library/Preferences/TeXShop.plist"
    export CRONTAB_CONTENT="0 4 * * * ${BREW_PREFIX}/bin/gh repo sync"
    run_doctor
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"2 setting(s) name a Homebrew path that no longer exists"* ]] || false
    [[ "${output}" == *"crontab:1: ${BREW_PREFIX}/bin/gh   → ${PRAETORIAN_PORT_PREFIX}/bin/gh"* ]] || false
    [[ "${output}" == *"~/Library/Preferences/TeXShop.plist: ${BREW_PREFIX}/bin/ps2pdf   → ${PRAETORIAN_PORT_PREFIX}/bin/ps2pdf"* ]] || false
}

@test "doctor: a binary plist written by plutil → a path followed by another string read whole" {
    local plist="${HOME}/Library/Preferences/TeXShop.plist"
    mkdir -p "${HOME}/Library/Preferences" "${PRAETORIAN_PORT_PREFIX}/bin"
    : >"${PRAETORIAN_PORT_PREFIX}/bin/dvipdf"
    printf '<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0">\n<dict>\n<key>a</key><string>%s/bin/dvipdf</string>\n<key>b</key><string>default</string>\n</dict>\n</plist>\n' \
        "${BREW_PREFIX}" >"${plist}"
    # A real binary plist needs the real plutil (macOS): the stub of the
    # Linux container only lints. Cut at its non-printable bytes, this one
    # reads ".../bin/dvipdfWdefault" ("W": the marker of a 7-byte string).
    plutil -convert binary1 "${plist}" 2>/dev/null || skip "no plutil to write a binary plist"
    run_doctor
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"~/Library/Preferences/TeXShop.plist: ${BREW_PREFIX}/bin/dvipdf   → ${PRAETORIAN_PORT_PREFIX}/bin/dvipdf"* ]] || false
}

@test "doctor: the MacPorts installer's backup copy of a shell file (.macports-saved_…) → not read" {
    printf 'export PATH="%s/opt/python@3.12/bin:/usr/bin"\n' "${BREW_PREFIX}" \
        >"${HOME}/.zprofile.macports-saved_2026-11-03_at_08:28:33"
    run_doctor
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"Settings: none found naming a Homebrew path that is gone"* ]] || false
}
