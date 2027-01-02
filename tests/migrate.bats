#!/usr/bin/env bats
#
# --migrate, --migrate-all and --migration-report tests (lib/migrate.sh):
# known traps, homepages, companion ports, port select, binaries on
# packages.macports.org, several migrations in one session. Same fakes as
# tests/macports.bats; uname -m and -r are faked too (an Intel Mac on macOS
# 15), so the archive names do not depend on the machine running the tests.
#
# Each @test runs in its own subshell: the exported variables are meant to
# stay local to it.
# shellcheck disable=SC2030,SC2031

setup() {
    export HOME="${BATS_TEST_TMPDIR}/home"
    mkdir -p "${HOME}"
    local sys="${BATS_TEST_TMPDIR}/sys"
    mkdir -p "${sys}"
    cat >"${sys}/uname" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
    -m) echo x86_64 ;;
    -r) echo 24.6.0 ;;
    *) # uname -s and the rest: the real one (tests/stubs/mktemp needs it)
        for u in /usr/bin/uname /bin/uname; do [[ ! -x "${u}" ]] || exec "${u}" "$@"; done
        exit 1
        ;;
esac
EOF
    chmod +x "${sys}/uname"
    export PATH="${sys}:${BATS_TEST_DIRNAME}/stubs:${PATH}"
    export BREW_CALLS="${BATS_TEST_TMPDIR}/brew_calls"
    export PORT_CALLS="${BATS_TEST_TMPDIR}/port_calls"
    export SUDO_CALLS="${BATS_TEST_TMPDIR}/sudo_calls"
    export OSASCRIPT_CALLS="${BATS_TEST_TMPDIR}/osascript_calls"
    export CURL_URLS="${BATS_TEST_TMPDIR}/curl_urls"
    : >"${BREW_CALLS}"
    : >"${PORT_CALLS}"
    : >"${SUDO_CALLS}"
    : >"${CURL_URLS}"
    export PRAETORIAN_PORT_PREFIX="${BATS_TEST_TMPDIR}/opt"
    PRAETORIAN="${BATS_TEST_DIRNAME}/../praetorian"
    MIGRATED="${HOME}/praetorian/migrated.tsv"
    # Fake MacPorts installed in every test of this file.
    mkdir -p "${PRAETORIAN_PORT_PREFIX}/bin"
    cp "${BATS_TEST_DIRNAME}/stubs/port" "${PRAETORIAN_PORT_PREFIX}/bin/port"
}

# in_praetorian '<bash code>': runs code with praetorian's functions loaded
# (sourcing doesn't run main).
in_praetorian() {
    bash -c "source '${PRAETORIAN}'; $1"
}

# --- Unit: names, homepages, versioned commands -------------------------------

@test "unit: homepage_verdict" {
    # Both ways round. The real pairs of the 2026-10-17 migration stay
    # "match"; anything that doesn't tell two projects apart is "unknown"
    # (a "match" puts the formula in --migrate-all's list).
    local pairs=(
        "match https://www.gnu.org/software/wget/ http://gnu.org/software/wget"
        "match https://www.cmake.org/ https://cmake.org"
        "match https://legacy.imagemagick.org https://imagemagick.org"
        "match https://www.gnu.org/software/make/ https://www.gnu.org/software/make/make.html"
        "match https://www.ansible.com/ https://github.com/ansible/ansible"
        "match https://github.com/mysql/mysql-server https://dev.mysql.com"
        "match https://www.bbc.co.uk/a http://news.bbc.co.uk/"
        "match https://GitHub.com/Foo/Bar.git https://foo.dev/docs/index.html"
        "match https://github.com/a/x.git https://github.com/a/x"
        "match https://foo.github.io https://github.com/foo/foo"
        "match https://cran.r-project.org/web/packages/foo/index.html https://cran.r-project.org/web/packages/foo/"
        "match https://cli.github.com https://cli.github.com/"
        "match https://gi.readthedocs.io/en/latest/ https://gi.readthedocs.io"
        "match https://foo.readthedocs.io/en/v2.1/api https://foo.readthedocs.io/en/latest/api"
        "match https://foo.github.com https://github.com/foo/foo"
        "mismatch https://smallstep.com https://www.kde.org"
        "mismatch https://www.gnu.org/software/guile/ https://www.gnu.org/software/make/"
        "mismatch https://jpeg.org/jpegxl/index.html https://github.com/libjxl/libjxl"
        "mismatch https://github.com/a/x https://github.com/b/x"
        "mismatch https://github.com/smallstep/cli https://github.com/smallstep/certificates"
        "mismatch https://github.com/google/foo https://github.com/google/bar"
        "mismatch https://code.google.com/p/foo https://code.google.com/p/bar"
        "mismatch https://hackage.haskell.org/package/foo https://hackage.haskell.org/package/bar"
        "mismatch https://cran.r-project.org/web/packages/foo https://cran.r-project.org/web/packages/bar"
        "mismatch https://rubygems.org/gems/foo https://rubygems.org/gems/bar"
        "mismatch https://ctan.org/pkg/foo https://ctan.org/pkg/bar"
        "mismatch https://pypi.org/project/foo https://pypi.org/project/bar"
        "mismatch https://metacpan.org/pod/Foo https://metacpan.org/pod/Bar"
        "mismatch https://cli.github.com https://desktop.github.com"
        "mismatch https://gist.github.com/alice/1 https://github.com/gist/foo"
        "mismatch https://docs.github.com/foo https://github.com/docs/bar"
        "mismatch https://alice.github.io https://bob.github.io"
        "mismatch https://foo.readthedocs.io/en/stable/ https://bar.readthedocs.io"
        "mismatch https://gitlab.gnome.org/GNOME/foo https://gitlab.gnome.org/GNOME/bar"
        "unknown https://github.com/alice/foo https://foo.sourceforge.net"
        "unknown https://github.com/alice/foo https://www.foo.org"
        "unknown https://git-lfs.com/ https://git-lfs.github.com/"
        "unknown https://sourceforge.net/ https://sourceforge.net/"
        "unknown https://hackage.haskell.org/package/ https://hackage.haskell.org/package"
        "unknown https://www.gnu.org/software/ https://gnu.org/software"
        "unknown https://github.com/google https://github.com/google/foo"
        "unknown https://a.example.com https://b.example.com"
        "unknown https://foo.sourceforge.net https://sourceforge.net/projects/foo"
        "unknown https://github.com/x/foo https://pypi.org/project/foo"
        "unknown not-a-url https://foo.org"
    )
    local line want a b expected=""
    for line in "${pairs[@]}"; do
        read -r want a b <<<"${line}"
        expected+="${want} ${a} ${b}"$'\n'"${want} ${b} ${a}"$'\n'
    done
    # One praetorian for all of them: loading it for each pair took 13 s.
    # shellcheck disable=SC2016  # expanded by the bash of in_praetorian
    run in_praetorian 'while read -r _ a b; do echo "$(homepage_verdict "${a}" "${b}") ${a} ${b}"; done' <<<"${expected%$'\n'}"
    diff <(printf '%s' "${expected}") <(printf '%s\n' "${output}")
    run in_praetorian "homepage_verdict '' https://x.org"
    [ "${output}" = "unknown" ]
}

@test "unit: known_port_spec" {
    run in_praetorian "known_port_spec step | cut -f1"
    [ "${output}" = "step-cli,step-ca" ]
    run in_praetorian "known_port_spec python@3.13 | cut -f1"
    [ "${output}" = "python313" ]
    run in_praetorian "known_port_spec postgresql@17 | cut -f1"
    [ "${output}" = "postgresql17" ]
    run in_praetorian "known_port_spec node | cut -f1"
    [ "${output}" = "nodejs24,npm11" ]
    # The newest terraform-1.N of the index, numerically.
    run in_praetorian "known_port_spec hashicorp/tap/terraform \$'terraform\nterraform-1.9\nterraform-1.16\nterraform-1.15' | cut -f1"
    [ "${output}" = "terraform-1.16" ]
    run in_praetorian "known_port_spec wget"
    [ "${output}" = "" ]
    # Another tap: its name says nothing about MacPorts.
    run in_praetorian "known_port_spec someone/tap/step"
    [ "${output}" = "" ]
}

@test "unit: is_versioned_alias" {
    touch "${PRAETORIAN_PORT_PREFIX}/bin/aclocal" "${PRAETORIAN_PORT_PREFIX}/bin/python3"
    run in_praetorian "is_versioned_alias aclocal-1.19 && is_versioned_alias python3.12 && echo yes"
    [ "${output}" = "yes" ]
    run in_praetorian "is_versioned_alias foo-2 || is_versioned_alias aclocal || echo no"
    [ "${output}" = "no" ]
}

@test "unit: brew_homepages reads the formula's own homepage only" {
    export BREW_HOMEPAGES="wget=https://www.gnu.org/software/wget/ hashicorp/tap/terraform=https://www.terraform.io"
    mkdir -p "${HOME}/praetorian/logs"
    run in_praetorian "brew_homepages wget hashicorp/tap/terraform"
    [ "${output}" = $'wget\thttps://www.gnu.org/software/wget/\nhashicorp/tap/terraform\thttps://www.terraform.io' ]
    # One unknown name: brew refuses them all, asked one by one.
    run in_praetorian "brew_homepages nope wget"
    [ "${output}" = $'wget\thttps://www.gnu.org/software/wget/' ]
}

# --- Known traps and homepages ----------------------------------------------------

@test "--migrate: known trap without =port → blocked with the exact command, nothing installed" {
    export BREW_LIST_FILES="/usr/local/Cellar/step/0.28/bin/step"
    export PORT_AVAILABLE="step step-cli step-ca"
    run "${PRAETORIAN}" --migrate step
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"BLOCKED: step has another spec in MacPorts: step=step-cli,step-ca"* ]] || false
    [[ "${output}" == *"KDE"* ]] || false
    [[ "${output}" == *"praetorian --migrate step=step-cli,step-ca"* ]] || false
    run grep -qw install "${PORT_CALLS}"
    [ "${status}" -eq 1 ]
    run grep -q '^uninstall' "${BREW_CALLS}"
    [ "${status}" -eq 1 ]
}

@test "--migrate: tap terraform without =port → the newest terraform-1.N suggested" {
    export BREW_LIST_FILES="/usr/local/Cellar/terraform/1.13.0/bin/terraform"
    export PORT_AVAILABLE="terraform terraform-1.9 terraform-1.15 terraform-1.16"
    run "${PRAETORIAN}" --migrate hashicorp/tap/terraform
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"praetorian --migrate hashicorp/tap/terraform=terraform-1.16"* ]] || false
}

@test "--migrate: same name, different homepage → blocked unless the port is named" {
    export BREW_LIST_FILES="/usr/local/Cellar/foo/1.0/bin/foo"
    export PORT_AVAILABLE="foo" PORT_CONTENTS="${PRAETORIAN_PORT_PREFIX}/bin/foo"
    export BREW_HOMEPAGES="foo=https://foo.dev" PORT_INFO="foo=1.0_0,https://www.kde.org,MIT"
    run "${PRAETORIAN}" --migrate foo
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"BLOCKED: foo may not be the same software as foo"* ]] || false
    [[ "${output}" == *"Homebrew https://foo.dev, MacPorts https://www.kde.org"* ]] || false
    [[ "${output}" == *"praetorian --migrate foo=foo"* ]] || false
    run grep -qw install "${PORT_CALLS}"
    [ "${status}" -eq 1 ]

    run "${PRAETORIAN}" --migrate foo=foo
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"foo may be a different project than foo"* ]] || false
    [[ "${output}" == *"foo migrated to MacPorts (foo)."* ]] || false
}

@test "--migrate: obsolete port (replaced_by) → blocked with the replacement, nothing installed" {
    export BREW_LIST_FILES="/usr/local/Cellar/docbook-xsl/1.79.2/share/docbook-xsl/VERSION"
    export PORT_AVAILABLE="docbook-xsl docbook-xsl-nons" PORT_REPLACED_BY="docbook-xsl=docbook-xsl-nons"
    run "${PRAETORIAN}" --migrate docbook-xsl
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"BLOCKED: docbook-xsl is obsolete in MacPorts: replaced by docbook-xsl-nons"* ]] || false
    [[ "${output}" == *"praetorian --migrate docbook-xsl=docbook-xsl-nons"* ]] || false
    # Stopped before the binary check: no request for the obsolete port.
    [ ! -s "${CURL_URLS}" ]
    run grep -qw install "${PORT_CALLS}"
    [ "${status}" -eq 1 ]

    # A companion: only that port is swapped in the suggested spec.
    export BREW_LIST_FILES="/usr/local/Cellar/foo/1.0/bin/foo"
    export PORT_AVAILABLE="foo foo-old foo-new" PORT_REPLACED_BY="foo-old=foo-new"
    run "${PRAETORIAN}" --migrate foo=foo,foo-old
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"praetorian --migrate foo=foo,foo-new"* ]] || false
}

@test "--migrate: same homepage → said so" {
    export BREW_LIST_FILES="/usr/local/Cellar/wget/1.25/bin/wget"
    export PORT_AVAILABLE="wget" PORT_CONTENTS="${PRAETORIAN_PORT_PREFIX}/bin/wget"
    export BREW_HOMEPAGES="wget=https://www.gnu.org/software/wget/" PORT_INFO="wget=1.25.0_1,https://www.gnu.org/software/wget/,GPL-3+"
    run "${PRAETORIAN}" --migrate wget
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"Same project: wget and wget have the same homepage"* ]] || false
}

# --- Settings that name the formula's Homebrew paths ---------------------------

# A Homebrew prefix with gh linked into bin as brew does, and the Git
# credential helper "gh auth setup-git" writes.
with_brew_gh() {
    export BREW_PREFIX="${BATS_TEST_TMPDIR}/brew"
    mkdir -p "${BREW_PREFIX}/Cellar/gh/2.60/bin" "${BREW_PREFIX}/bin"
    : >"${BREW_PREFIX}/Cellar/gh/2.60/bin/gh"
    ln -s ../Cellar/gh/2.60/bin/gh "${BREW_PREFIX}/bin/gh"
    export BREW_LIST_FILES="${BREW_PREFIX}/Cellar/gh/2.60/bin/gh"
    printf '[credential "https://github.com"]\n\thelper = !%s/bin/gh auth git-credential\n' "${BREW_PREFIX}" >"${HOME}/.gitconfig"
}

@test "--migrate: a setting names the formula's command (~/.gitconfig) → warned, not blocked, listed again with the MacPorts path" {
    with_brew_gh
    export PORT_AVAILABLE="gh" PORT_CONTENTS="${PRAETORIAN_PORT_PREFIX}/bin/gh"
    run "${PRAETORIAN}" --migrate gh
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"1 setting(s) name Homebrew paths of gh"* ]] || false
    [[ "${output}" == *"- ~/.gitconfig:2: ${BREW_PREFIX}/bin/gh"$'\n'* ]] || false
    grep -qx 'uninstall --formula gh' "${BREW_CALLS}"
    [[ "${output}" == *"1 setting(s) still name the Homebrew paths of gh"* ]] || false
    [[ "${output}" == *"- ~/.gitconfig:2: ${BREW_PREFIX}/bin/gh → ${PRAETORIAN_PORT_PREFIX}/bin/gh"* ]] || false
}

@test "--migrate: no setting names the formula → said so, nothing to change afterwards" {
    with_brew_gh
    rm "${HOME}/.gitconfig"
    # Another formula's command, a comment and a backup copy don't count.
    printf 'helper = !%s/bin/wget\n# was: %s/bin/gh\n' "${BREW_PREFIX}" "${BREW_PREFIX}" >"${HOME}/.gitconfig"
    printf 'x = %s/bin/gh\n' "${BREW_PREFIX}" >"${HOME}/.gitconfig.before-migration"
    export PORT_AVAILABLE="gh" PORT_CONTENTS="${PRAETORIAN_PORT_PREFIX}/bin/gh"
    run "${PRAETORIAN}" --migrate gh
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"No other setting found naming the Homebrew paths of gh"* ]] || false
    [[ "${output}" != *"still name the Homebrew paths"* ]] || false
}

@test "--migration-report: a setting names a formula's path → noted on its line, still in --migrate-all's list" {
    with_brew_gh
    export BREW_LEAVES=gh PORT_AVAILABLE="gh"
    export BREW_HOMEPAGES="gh=https://cli.github.com/" PORT_INFO="gh=2.60.0_0,https://cli.github.com/,MIT"
    run "${PRAETORIAN}" --migration-report
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"- gh (settings name it: ~/.gitconfig)"* ]] || false
    [[ "${output}" == *"migrates the 1 of them"* ]] || false
    [[ "${output}" == *"\"(settings name it: …)\": files outside your shell startup files"* ]] || false
    [[ "${output}" != *"The [ ] notes will block"* ]] || false
}

@test "unit: settings_scan, where it looks and what it skips" {
    export BREW_PREFIX="${BATS_TEST_TMPDIR}/brew" PRAETORIAN_DOCTOR_ROOT="${BATS_TEST_TMPDIR}/root"
    local app="${HOME}/Library/Application Support/Editor"
    mkdir -p "${BREW_PREFIX}/Cellar/gh/2.60/bin" "${BREW_PREFIX}/bin" "${BREW_PREFIX}/opt" \
        "${app}/Cache" "${app}/extensions/x" "${HOME}/.config/tool" "${PRAETORIAN_DOCTOR_ROOT}/Library/LaunchDaemons"
    : >"${BREW_PREFIX}/Cellar/gh/2.60/bin/gh"
    ln -s ../Cellar/gh/2.60/bin/gh "${BREW_PREFIX}/bin/gh"
    ln -s ../Cellar/gh/2.60 "${BREW_PREFIX}/opt/gh"
    printf '{"git": "%s/bin/gh", "py": "%s/opt/python@3.12/bin/python3"}\n' "${BREW_PREFIX}" "${BREW_PREFIX}" >"${app}/settings.json"
    printf '{"git": "%s/bin/gh"}\n' "${BREW_PREFIX}" >"${app}/Cache/state.json"
    printf '{"git": "%s/bin/gh"}\n' "${BREW_PREFIX}" >"${app}/extensions/x/package.json"
    printf 'chat about %s/bin/gh\n' "${BREW_PREFIX}" >"${app}/chat.log"
    printf 'tool = "%s/Cellar/gh/2.60/bin/gh"\n' "${BREW_PREFIX}" >"${HOME}/.config/tool/config.toml"
    printf '<string>%s/sbin/daemon</string>\n' "${BREW_PREFIX}" >"${PRAETORIAN_DOCTOR_ROOT}/Library/LaunchDaemons/org.example.plist"
    # In a shell startup file: bin/ paths only (opt/ ones block a migration already).
    # shellcheck disable=SC2016  # $PATH stays literal: it's the file's content
    printf 'alias g=%s/bin/gh\nexport PATH=%s/opt/gh/bin:$PATH\n' "${BREW_PREFIX}" "${BREW_PREFIX}" >"${HOME}/.zshrc"
    # The end of a longer path isn't the prefix.
    printf 'x = /Volumes/disk%s/bin/gh\n' "${BREW_PREFIX}" >"${HOME}/.otherrc"
    export CRONTAB_CONTENT="0 4 * * * ${BREW_PREFIX}/bin/gh repo sync"
    # shellcheck disable=SC2016  # expanded by the inner bash
    run in_praetorian 'settings_scan "${BREW_PREFIX}"; printf "%s" "${SETTINGS_HITS}" | sed "s#${BREW_PREFIX}#P#g; s#${PRAETORIAN_DOCTOR_ROOT}#R#g" | sort'
    [ "${status}" -eq 0 ]
    local expected
    expected=$(printf '%s\n' \
        $'?\tR/Library/LaunchDaemons/org.example.plist:1\tP/sbin/daemon' \
        $'gh\tcrontab:1\tP/bin/gh' \
        $'gh\t~/.config/tool/config.toml:1\tP/Cellar/gh' \
        $'gh\t~/.zshrc:1\tP/bin/gh' \
        $'gh\t~/Library/Application Support/Editor/settings.json:1\tP/bin/gh' \
        $'python@3.12\t~/Library/Application Support/Editor/settings.json:1\tP/opt/python@3.12' | sort)
    [ "${output}" = "${expected}" ]
}

# --- Companion ports, port select, versioned names ----------------------------

@test "--migrate: companion ports installed, commands checked across all of them" {
    export BREW_LIST_FILES=$'/usr/local/Cellar/step/0.28/bin/step\n/usr/local/Cellar/step/0.28/bin/step-ca'
    export PORT_AVAILABLE="step-cli step-ca"
    export PORT_FILES="step-cli=bin/step step-ca=bin/step-ca"
    run "${PRAETORIAN}" --migrate step=step-cli,step-ca
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"Migration: step (Homebrew) → step-cli + step-ca (MacPorts)"* ]] || false
    [[ "${output}" == *"from step-cli: step "* ]] || false
    [[ "${output}" == *"from step-ca: step-ca "* ]] || false
    grep -qx -- '-N install step-cli' "${PORT_CALLS}"
    grep -qx -- '-N install step-ca' "${PORT_CALLS}"
    grep -qx 'uninstall --formula step' "${BREW_CALLS}"
    run cut -f1,2 "${MIGRATED}"
    [ "${output}" = $'step\tstep-cli,step-ca' ]
}

@test "--migrate: companion already active → marked as requested, not reinstalled" {
    export BREW_LIST_FILES=$'/usr/local/Cellar/rust/1.90/bin/rustc\n/usr/local/Cellar/rust/1.90/bin/cargo'
    export PORT_AVAILABLE="rust cargo" PORT_ACTIVE="cargo"
    export PORT_FILES="rust=bin/rustc"
    touch "${PRAETORIAN_PORT_PREFIX}/bin/cargo"
    run "${PRAETORIAN}" --migrate rust=rust,cargo
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"from rust: rustc "* ]] || false
    # cargo isn't in "port contents rust": from another port.
    [[ "${output}" == *"from port select links or other ports: cargo"* ]] || false
    grep -qx -- '-N install rust' "${PORT_CALLS}"
    grep -qx -- '-N setrequested cargo' "${PORT_CALLS}"
    run grep -qx -- '-N install cargo' "${PORT_CALLS}"
    [ "${status}" -eq 1 ]
}

@test "--migrate: command missing → port select for a group set to none, then checked again" {
    export BREW_LIST_FILES="/usr/local/Cellar/terraform/1.13.0/bin/terraform"
    export PORT_AVAILABLE="terraform-1.16" PORT_FILES="terraform-1.16=bin/terraform-1.16"
    export PORT_SELECT="terraform=none=terraform1.16 python3=python313=python312,python313"
    export PORT_SELECT_FILES="terraform1.16=bin/terraform"
    run "${PRAETORIAN}" --migrate hashicorp/tap/terraform=terraform-1.16
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"Selecting terraform1.16 for terraform (port select)"* ]] || false
    [[ "${output}" == *"hashicorp/tap/terraform migrated to MacPorts (terraform-1.16)."* ]] || false
    grep -qx -- 'select --set terraform terraform1.16' "${PORT_CALLS}"
    grep -q 'select --set terraform terraform1.16' "${SUDO_CALLS}"
    # A group already chosen is never touched.
    run grep -q 'select --set python3' "${PORT_CALLS}"
    [ "${status}" -eq 1 ]
}

@test "--migrate: group already set to something else → not changed, blocked" {
    export BREW_LIST_FILES="/usr/local/Cellar/guile/3.0.10/bin/guile"
    export PORT_AVAILABLE="guile-3.0" PORT_FILES="guile-3.0=bin/guile-3.0"
    export PORT_SELECT="guile=guile-2.2=guile-2.2,guile-3.0"
    run "${PRAETORIAN}" --migrate guile=guile-3.0
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"doesn't provide every command of guile"* ]] || false
    [[ "${output}" == *"Missing in ${PRAETORIAN_PORT_PREFIX}/bin and sbin: guile "* ]] || false
    run grep -q 'select --set' "${PORT_CALLS}"
    [ "${status}" -eq 1 ]
    run grep -q '^uninstall' "${BREW_CALLS}"
    [ "${status}" -eq 1 ]
}

@test "--migrate: only another version in a command's name → harmless, migrated" {
    export BREW_LIST_FILES=$'/usr/local/Cellar/automake/1.19/bin/aclocal\n/usr/local/Cellar/automake/1.19/bin/aclocal-1.19'
    export PORT_AVAILABLE="automake" PORT_FILES="automake=bin/aclocal,bin/aclocal-1.18"
    run "${PRAETORIAN}" --migrate automake
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"Harmless differences (another version in the name, the plain name is there): aclocal-1.19"* ]] || false
    grep -qx 'uninstall --formula automake' "${BREW_CALLS}"
}

# --- Precompiled binaries ---------------------------------------------------------

@test "--migrate: no binary for this Mac → blocked, an older version with one suggested" {
    export BREW_LIST_FILES=$'/usr/local/Cellar/node/26.1/bin/node\n/usr/local/Cellar/node/26.1/bin/npm'
    export PORT_AVAILABLE="nodejs22 nodejs24 nodejs26 npm11"
    export PORT_FILES="nodejs26=bin/node npm11=bin/npm"
    export CURL_PACKAGES="nodejs24-1.0_0.darwin_24.x86_64.tbz2 npm11-1.0_0.any_any.noarch.tbz2"
    run "${PRAETORIAN}" --migrate node=nodejs26,npm11
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"BLOCKED: no precompiled MacPorts binary of nodejs26 for this Mac"* ]] || false
    [[ "${output}" == *"(darwin 24) on x86_64"* ]] || false
    [[ "${output}" == *"nodejs24 has a binary: praetorian --migrate node=nodejs24,npm11"* ]] || false
    [[ "${output}" == *"praetorian --allow-build --migrate node=nodejs26,npm11"* ]] || false
    grep -qx 'https://packages.macports.org/nodejs26/nodejs26-1.0_0.darwin_24.x86_64.tbz2' "${CURL_URLS}"
    grep -qx 'https://packages.macports.org/nodejs26/nodejs26-1.0_0.any_any.noarch.tbz2' "${CURL_URLS}"
    run grep -qw install "${PORT_CALLS}"
    [ "${status}" -eq 1 ]

    run "${PRAETORIAN}" --allow-build --migrate node=nodejs26,npm11
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"MacPorts will compile from source (--allow-build)"* ]] || false
    grep -qx -- '-N install nodejs26' "${PORT_CALLS}"
}

@test "--migrate: archive name carries the default variants" {
    export BREW_LIST_FILES="/usr/local/Cellar/wget/1.25/bin/wget"
    export PORT_AVAILABLE="wget" PORT_CONTENTS="${PRAETORIAN_PORT_PREFIX}/bin/wget"
    export PORT_INFO="wget=1.25.0_1,,GPL-3+" PORT_DEFAULT_VARIANTS="wget=ssl,gnutls"
    export CURL_PACKAGES="wget-1.25.0_1+gnutls+ssl.darwin_24.x86_64.tbz2"
    run "${PRAETORIAN}" --migrate wget
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"Precompiled binary of wget available for this Mac"* ]] || false
    [ "$(wc -l <"${CURL_URLS}" | tr -d ' ')" -eq 1 ]
}

@test "--migrate: packages.macports.org unreachable or license without binary → not blocking" {
    export BREW_LIST_FILES="/usr/local/Cellar/wget/1.25/bin/wget"
    export PORT_AVAILABLE="wget" PORT_CONTENTS="${PRAETORIAN_PORT_PREFIX}/bin/wget"
    export CURL_PACKAGES=offline
    run "${PRAETORIAN}" --migrate wget
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"binary not checked (packages.macports.org didn't answer)"* ]] || false
    # One request only: no waiting for every timeout.
    [ "$(wc -l <"${CURL_URLS}" | tr -d ' ')" -eq 1 ]

    : >"${CURL_URLS}"
    export BREW_LIST_FILES="/usr/local/Cellar/terraform/1.13.0/bin/terraform"
    export PORT_AVAILABLE="terraform-1.16" PORT_INFO="terraform-1.16=1.16.6_0,,Commercial"
    export PORT_FILES="terraform-1.16=bin/terraform" CURL_PACKAGES=""
    run "${PRAETORIAN}" --migrate hashicorp/tap/terraform=terraform-1.16
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"its license doesn't let MacPorts distribute one"* ]] || false
    [ ! -s "${CURL_URLS}" ]
}

@test "--migrate: a 404 is a 404 whatever curl's exit code (macOS curl 8.7.1 over HTTP/2: 56) → next archive name tried" {
    export BREW_LIST_FILES="/usr/local/Cellar/automake/1.19/bin/automake"
    export PORT_AVAILABLE="automake" PORT_FILES="automake=bin/automake"
    export CURL_404_RC=56 CURL_PACKAGES="automake-1.0_0.any_any.noarch.tbz2"
    run "${PRAETORIAN}" --dry-run --migrate automake
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"Precompiled binary of automake available for this Mac"* ]] || false
    [[ "${output}" != *"didn't answer"* ]] || false
    [ "$(wc -l <"${CURL_URLS}" | tr -d ' ')" -eq 4 ]
    grep -qx 'https://packages.macports.org/automake/automake-1.0_0.any_any.noarch.tbz2' "${CURL_URLS}"
}

@test "--migrate: packages.macports.org answering 503 or 403 → no verdict, not blocking" {
    export BREW_LIST_FILES="/usr/local/Cellar/wget/1.25/bin/wget"
    export PORT_AVAILABLE="wget" PORT_CONTENTS="${PRAETORIAN_PORT_PREFIX}/bin/wget"
    for code in 503 403; do
        : >"${CURL_URLS}"
        export CURL_HTTP_ERROR=${code}
        run "${PRAETORIAN}" --dry-run --migrate wget
        [ "${status}" -eq 0 ]
        [[ "${output}" == *"binary not checked (packages.macports.org didn't answer)"* ]] || false
        [[ "${output}" != *"BLOCKED"* ]] || false
        [ "$(wc -l <"${CURL_URLS}" | tr -d ' ')" -eq 1 ]
    done
}

@test "--migrate: no binary, and no archive of any version of the port (its directory answers 404) → no \"few days\" line" {
    export BREW_LIST_FILES="/usr/local/Cellar/foo/1.0/bin/foo"
    export PORT_AVAILABLE="foo" PORT_FILES="foo=bin/foo" CURL_PACKAGES="" CURL_PORT_DIRS="foo=404"
    run "${PRAETORIAN}" --migrate foo
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"BLOCKED: no precompiled MacPorts binary of foo for this Mac"* ]] || false
    [[ "${output}" == *"No archive of any version of foo so far; unless the port is new, a binary is unlikely to come."* ]] || false
    [[ "${output}" == *"praetorian --allow-build --migrate foo"* ]] || false
    [[ "${output}" != *"few days"* ]] || false
    grep -qx 'https://packages.macports.org/foo/' "${CURL_URLS}"

    # --allow-build: no block, so no request on the directory.
    : >"${CURL_URLS}"
    run "${PRAETORIAN}" --allow-build --migrate foo
    [ "${status}" -eq 0 ]
    run grep -q '/foo/$' "${CURL_URLS}"
    [ "${status}" -eq 1 ]
}

@test "--migrate: no binary, the port's directory answering a redirect, another status or nothing → today's message" {
    export BREW_LIST_FILES="/usr/local/Cellar/foo/1.0/bin/foo"
    export PORT_AVAILABLE="foo" PORT_FILES="foo=bin/foo" CURL_PACKAGES=""
    for code in 301 403 503 000; do
        : >"${CURL_URLS}"
        export CURL_PORT_DIRS="foo=${code}"
        run "${PRAETORIAN}" --migrate foo
        [ "${status}" -eq 2 ]
        [[ "${output}" == *"Or keep foo in Homebrew for now: binaries often appear a few days after a new version."* ]] || false
        [[ "${output}" != *"any version"* ]] || false
        grep -qx 'https://packages.macports.org/foo/' "${CURL_URLS}"
    done
}

@test "--migrate: two ports without a binary → the \"few days\" line only goes when both directories answer 404" {
    export BREW_LIST_FILES=$'/usr/local/Cellar/foo/1.0/bin/foo\n/usr/local/Cellar/foo/1.0/bin/bar'
    export PORT_AVAILABLE="foo bar" PORT_FILES="foo=bin/foo bar=bin/bar" CURL_PACKAGES=""
    export CURL_PORT_DIRS="bar=404"
    run "${PRAETORIAN}" --migrate foo=foo,bar
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"no archive of foo bar for"* ]] || false
    [[ "${output}" == *"No archive of any version of bar so far; unless the port is new"* ]] || false
    [[ "${output}" == *"binaries often appear a few days after a new version"* ]] || false

    export CURL_PORT_DIRS="foo=404 bar=404"
    run "${PRAETORIAN}" --migrate foo=foo,bar
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"No archive of any version of foo bar so far; unless they are new, binaries are unlikely to come."* ]] || false
    [[ "${output}" != *"few days"* ]] || false

    # No answer for the first: the second isn't asked (it would only wait).
    : >"${CURL_URLS}"
    export CURL_PORT_DIRS="foo=000 bar=404"
    run "${PRAETORIAN}" --migrate foo=foo,bar
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"few days"* ]] || false
    [[ "${output}" != *"any version"* ]] || false
    run grep -q '/bar/$' "${CURL_URLS}"
    [ "${status}" -eq 1 ]
}

# --- Dry-run and programs outside Homebrew ------------------------------------------

@test "--migrate --dry-run: plan per port, nothing installed, no sudo" {
    export BREW_LIST_FILES=$'/usr/local/Cellar/rust/1.90/bin/rustc\n/usr/local/Cellar/rust/1.90/bin/cargo'
    export PORT_AVAILABLE="rust cargo" PORT_ACTIVE="cargo"
    run "${PRAETORIAN}" --dry-run --migrate rust=rust,cargo
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"1. sudo port -N install rust"* ]] || false
    [[ "${output}" == *"2. sudo port -N setrequested cargo   (already installed"* ]] || false
    run grep -qwE 'install|setrequested|select' "${PORT_CALLS}"
    [ "${status}" -eq 1 ]
    [ ! -s "${SUDO_CALLS}" ]
    run grep -q '^uninstall' "${BREW_CALLS}"
    [ "${status}" -eq 1 ]
}

@test "--migrate: program outside Homebrew uses the formula → blocked before the uninstall" {
    export BREW_LIST_FILES="/usr/local/Cellar/python@3.12/3.12.9/bin/python3.12"
    export PORT_AVAILABLE="python312" PORT_FILES="python312=bin/python3.12"
    export PRAETORIAN_CAFFEINATED=1
    # shellcheck disable=SC2016  # $1 is expanded by the inner bash
    run in_praetorian 'formula_external_users() { echo "pipx environment poetry (python3.12 from $1)"; }; main --migrate python@3.12=python312'
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"BLOCKED: programs outside Homebrew still use python@3.12"* ]] || false
    [[ "${output}" == *"pipx environment poetry (python3.12 from python@3.12)"* ]] || false
    [[ "${output}" == *"pipx reinstall <package> --python ${PRAETORIAN_PORT_PREFIX}/bin/python3.12"* ]] || false
    grep -qx -- '-N install python312' "${PORT_CALLS}"
    run grep -q '^uninstall' "${BREW_CALLS}"
    [ "${status}" -eq 1 ]
    [ ! -e "${MIGRATED}" ]
}

@test "--migrate: a program outside Homebrew loads a library of the formula → blocked, the others go on" {
    export BREW_PREFIX="${BATS_TEST_TMPDIR}/brew"
    export BREW_LIST_FILES=$'/usr/local/Cellar/gmp/6.3.0/lib/libgmp.10.dylib\n/usr/local/Cellar/wget/1.25/bin/wget'
    export PORT_AVAILABLE="gmp wget" PORT_FILES="wget=bin/wget"
    mkdir -p "${HOME}/.rbenv/versions/3.4.1/bin"
    printf '\001%s\000' "${BREW_PREFIX}/opt/gmp/lib/libgmp.10.dylib" >"${HOME}/.rbenv/versions/3.4.1/bin/ruby"
    chmod +x "${HOME}/.rbenv/versions/3.4.1/bin/ruby"
    run "${PRAETORIAN}" --migrate gmp --migrate wget
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"BLOCKED: programs outside Homebrew still use gmp"*"~/.rbenv/versions/3.4.1/bin/ruby (loads libgmp.10.dylib)"* ]] || false
    [[ "${output}" == *"without Homebrew's gmp"* ]] || false
    [[ "${output}" == *"No program found outside Homebrew that uses wget"* ]] || false
    [ "$(grep '^uninstall' "${BREW_CALLS}")" = "uninstall --formula wget" ]
}

@test "--migrate: the Python of a pipx environment is kept by the uninstall's autoremove" {
    export BREW_PREFIX="${BATS_TEST_TMPDIR}/brew" BREW_KEEP_LOG="${BATS_TEST_TMPDIR}/keep"
    unset PIPX_HOME HOMEBREW_NO_CLEANUP_FORMULAE
    mkdir -p "${BREW_PREFIX}/opt" "${BREW_PREFIX}/Cellar/python@3.13/3.13.5/bin"
    printf '#!/bin/sh\n' >"${BREW_PREFIX}/Cellar/python@3.13/3.13.5/bin/python3.13"
    chmod +x "${BREW_PREFIX}/Cellar/python@3.13/3.13.5/bin/python3.13"
    ln -s ../Cellar/python@3.13/3.13.5 "${BREW_PREFIX}/opt/python@3.13"
    local v="${HOME}/.local/pipx/venvs/poetry"
    mkdir -p "${v}/bin"
    ln -s "${BREW_PREFIX}/opt/python@3.13/bin/python3.13" "${v}/bin/python3.13"
    printf 'home = %s\nversion = 3.13.5\n' "${BREW_PREFIX}/opt/python@3.13/bin" >"${v}/pyvenv.cfg"
    export BREW_LIST_FILES="/usr/local/Cellar/app/2.0/bin/app"
    export PORT_AVAILABLE="app" PORT_FILES="app=bin/app"
    run "${PRAETORIAN}" --migrate app
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"python@3.13 stays in Homebrew"* ]] || false
    grep -qxF 'uninstall --formula app [python@3.13]' "${BREW_KEEP_LOG}"
}

# --- Several migrations in one session --------------------------------------------

@test "batch: a formula others depend on waits for them, then goes" {
    export BREW_LIST_FILES=$'/usr/local/Cellar/libfoo/1.0/bin/foo-config\n/usr/local/Cellar/app/2.0/bin/app'
    export PORT_AVAILABLE="libfoo app" PORT_FILES="libfoo=bin/foo-config app=bin/app"
    export BREW_USES_MAP="libfoo:app"
    run "${PRAETORIAN}" --migrate libfoo --migrate app
    [ "${status}" -eq 0 ]
    [ "$(grep '^uninstall' "${BREW_CALLS}" | tr '\n' ' ')" = "uninstall --formula app uninstall --formula libfoo " ]
    [[ "${output}" == *"Migrations: one line per formula"* ]] || false
    [[ "${output}" == *"app: migrated"* ]] || false
    [[ "${output}" == *"libfoo: migrated"* ]] || false
    [[ "${output}" == *"2 migrated, 0 blocked, 0 skipped."* ]] || false
    [[ "${output}" != *"BLOCKED"* ]] || false
}

@test "batch: three formulae in a chain, asked for in the wrong order → each waits for the next" {
    export BREW_LIST_FILES=$'/usr/local/Cellar/base/1/bin/base\n/usr/local/Cellar/mid/1/bin/mid\n/usr/local/Cellar/top/1/bin/top'
    export PORT_AVAILABLE="base mid top" PORT_FILES="base=bin/base mid=bin/mid top=bin/top"
    export BREW_USES_MAP="base:mid,top mid:top"
    run "${PRAETORIAN}" --migrate base --migrate mid --migrate top
    [ "${status}" -eq 0 ]
    [ "$(grep '^uninstall' "${BREW_CALLS}" | tr '\n' ' ')" = "uninstall --formula top uninstall --formula mid uninstall --formula base " ]
    [[ "${output}" == *"3 migrated, 0 blocked, 0 skipped."* ]] || false
}

@test "batch: a blocked formula doesn't stop the others, code 2, one line each" {
    export BREW_LIST_FILES=$'/usr/local/Cellar/wget/1.25/bin/wget\n/usr/local/Cellar/step/0.28/bin/step'
    export PORT_AVAILABLE="wget step step-cli" PORT_FILES="wget=bin/wget"
    run "${PRAETORIAN}" --migrate step --migrate wget --migrate wget=wget
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"step: blocked: step has another spec in MacPorts: step=step-cli,step-ca"* ]] || false
    [[ "${output}" == *"wget: migrated"* ]] || false
    [[ "${output}" == *"wget=wget: skipped: wget already in the list"* ]] || false
    [[ "${output}" == *"1 migrated, 1 blocked, 1 skipped."* ]] || false
    grep -qx 'uninstall --formula wget' "${BREW_CALLS}"
}

@test "batch --dry-run: dependency order simulated, nothing changed" {
    export BREW_LIST_FILES=$'/usr/local/Cellar/libfoo/1.0/bin/foo-config\n/usr/local/Cellar/app/2.0/bin/app'
    export PORT_AVAILABLE="libfoo app"
    export BREW_USES_MAP="libfoo:app"
    run "${PRAETORIAN}" --dry-run --migrate libfoo --migrate app
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"app: checks passed (dry-run, nothing changed)"* ]] || false
    [[ "${output}" == *"libfoo: checks passed (dry-run, nothing changed)"* ]] || false
    [[ "${output}" == *"2 ready, 0 blocked, 0 skipped (dry-run: nothing was changed)."* ]] || false
    run grep -qw install "${PORT_CALLS}"
    [ "${status}" -eq 1 ]
    run grep -q '^uninstall' "${BREW_CALLS}"
    [ "${status}" -eq 1 ]
}

@test "--migrate-all: only same name + same homepage + no note" {
    export BREW_LEAVES=$'wget\nstep\nfoo\nbar\nqux'
    export BREW_LIST_FILES=$'/usr/local/Cellar/wget/1.25/bin/wget\n/usr/local/Cellar/qux/1/bin/qux'
    export PORT_AVAILABLE="wget step step-cli step-ca foo bar qux" PORT_FILES="wget=bin/wget qux=bin/qux"
    export BREW_HOMEPAGES="wget=https://www.gnu.org/software/wget/ foo=https://foo.dev bar=https://bar.dev qux=https://qux.org"
    export PORT_INFO="wget=1.0_0,https://www.gnu.org/software/wget/,GPL foo=1.0_0,https://www.kde.org,MIT qux=1.0_0,https://qux.org,MIT"
    # qux: referenced in ~/.zshrc, left out.
    export BREW_PREFIX=/usr/local
    # shellcheck disable=SC2016  # $PATH stays literal: it's the file's content
    echo 'export PATH=/usr/local/opt/qux/bin:$PATH' >"${HOME}/.zshrc"
    run "${PRAETORIAN}" --migrate-all
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"1 formula(e) with the same name and the same homepage in MacPorts, nothing blocking: wget"* ]] || false
    [[ "${output}" == *"wget: migrated"* ]] || false
    [ "$(grep -c '^uninstall' "${BREW_CALLS}")" -eq 1 ]
    grep -qx 'uninstall --formula wget' "${BREW_CALLS}"
}

@test "--migrate-all: inconclusive homepages and invalid names left out" {
    # baz: github.com/alice/baz and baz.org only share the name → not ready.
    # x..y: not a formula name (brew leaves is not trusted) → skipped.
    export BREW_LEAVES=$'wget\nbaz\nx..y'
    export BREW_LIST_FILES="/usr/local/Cellar/wget/1.25/bin/wget"
    export PORT_AVAILABLE="wget baz x..y" PORT_FILES="wget=bin/wget"
    export BREW_HOMEPAGES="wget=https://www.gnu.org/software/wget/ baz=https://github.com/alice/baz x..y=https://x.org"
    export PORT_INFO="wget=1.0_0,https://www.gnu.org/software/wget/,GPL baz=1.0_0,https://www.baz.org,MIT x..y=1.0_0,https://x.org,MIT"
    run "${PRAETORIAN}" --migrate-all
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"2 formula(e) with the same name and the same homepage in MacPorts, nothing blocking: wget x..y"* ]] || false
    [[ "${output}" == *"wget: migrated"* ]] || false
    [[ "${output}" == *"x..y: skipped: invalid name"* ]] || false
    [[ "${output}" != *"baz: "* ]] || false
    run grep -F 'x..y' "${PORT_CALLS}" "${SUDO_CALLS}"
    [[ "${output}" != *install* ]] || false
    run grep -E 'baz|x\.\.y' "${BREW_CALLS}"
    [[ "${output}" != *uninstall* ]] || false
    [ "$(grep -c '^uninstall' "${BREW_CALLS}")" -eq 1 ]
}

@test "--migrate-all --dry-run: nothing changed" {
    export BREW_LEAVES="wget"
    export BREW_LIST_FILES="/usr/local/Cellar/wget/1.25/bin/wget"
    export PORT_AVAILABLE="wget" BREW_HOMEPAGES="wget=https://www.gnu.org/software/wget/"
    export PORT_INFO="wget=1.0_0,https://www.gnu.org/software/wget/,GPL"
    run "${PRAETORIAN}" --dry-run --migrate-all
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"wget: checks passed (dry-run, nothing changed)"* ]] || false
    run grep -qw install "${PORT_CALLS}"
    [ "${status}" -eq 1 ]
    run grep -q '^uninstall' "${BREW_CALLS}"
    [ "${status}" -eq 1 ]
    [ ! -s "${SUDO_CALLS}" ]
}

# all_ready <formula>…: brew leaves, ports, homepages and files for
# formulae --migrate-all takes (same name, same homepage).
all_ready() {
    local f leaves="" hp="" info="" files="" pfiles=""
    for f in "$@"; do
        leaves+="${leaves:+$'\n'}${f}"
        hp+=" ${f}=https://${f}.org"
        info+=" ${f}=1.0_0,https://${f}.org,MIT"
        files+="${files:+$'\n'}/usr/local/Cellar/${f}/1.0/bin/${f}"
        pfiles+=" ${f}=bin/${f}"
    done
    export BREW_LEAVES="${leaves}" BREW_HOMEPAGES="${hp# }" PORT_INFO="${info# }"
    export BREW_LIST_FILES="${files}" PORT_AVAILABLE="$*" PORT_FILES="${pfiles# }"
}

@test "--migrate-all --limit: a blocked formula doesn't count; the rest is skipped, never tried" {
    all_ready aaa bbb ccc ddd
    # bbb: no binary for this Mac → blocked.
    export CURL_PACKAGES="aaa-1.0_0.darwin_24.x86_64.tbz2 ccc-1.0_0.darwin_24.x86_64.tbz2 ddd-1.0_0.darwin_24.x86_64.tbz2"
    run "${PRAETORIAN}" --migrate-all --limit 2
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"aaa: migrated"* ]] || false
    [[ "${output}" == *"bbb: blocked: no precompiled MacPorts binary of bbb"* ]] || false
    [[ "${output}" == *"ccc: migrated"* ]] || false
    [[ "${output}" == *"ddd: skipped: --limit reached"* ]] || false
    [[ "${output}" == *"--limit 2 reached"* ]] || false
    [[ "${output}" == *"2 migrated, 1 blocked, 1 skipped."* ]] || false
    # Read while the list was built, never tried: no check, install or uninstall.
    grep -qx -- '-N install aaa' "${PORT_CALLS}"
    run grep -qx -- '-N install ddd' "${PORT_CALLS}"
    [ "${status}" -eq 1 ]
    run grep -qx 'uninstall --formula ddd' "${BREW_CALLS}"
    [ "${status}" -eq 1 ]
    run grep -w ddd "${CURL_URLS}"
    [ "${status}" -eq 1 ]
}

@test "--migrate-all --limit: counted in the order of migration (a formula waiting on a dependent goes later), no last pass; --migrate ones not counted" {
    all_ready libfoo app wget zed
    export BREW_LEAVES=$'libfoo\napp\nwget' BREW_USES_MAP="libfoo:app"
    # The dry run prints libfoo first, but it waits for app.
    run "${PRAETORIAN}" --dry-run --migrate-all --limit 1
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"app: checks passed (dry-run, nothing changed)"* ]] || false
    [[ "${output}" == *"libfoo: skipped: --limit reached"* ]] || false
    [[ "${output}" == *"wget: skipped: --limit reached"* ]] || false
    [[ "${output}" == *"1 ready, 0 blocked, 2 skipped (dry-run: nothing was changed)."* ]] || false

    # Real run: app and wget migrated; libfoo, waiting, gets no last try.
    # zed, given with --migrate, goes first and isn't counted.
    run "${PRAETORIAN}" --migrate zed --migrate-all --limit 2
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"zed: migrated"* ]] || false
    [[ "${output}" == *"app: migrated"* ]] || false
    [[ "${output}" == *"wget: migrated"* ]] || false
    [[ "${output}" == *"libfoo: skipped: --limit reached"* ]] || false
    [[ "${output}" == *"3 migrated, 0 blocked, 1 skipped."* ]] || false
    grep -qx -- '-N install app' "${PORT_CALLS}"
    run grep -qx -- '-N install libfoo' "${PORT_CALLS}"
    [ "${status}" -eq 1 ]

    # Two still waiting at the end (keep, outside the list, uses both):
    # without --limit each gets one last try; with the limit reached, none.
    # New names: the stub remembers what the run above uninstalled.
    all_ready liba libb tool
    export BREW_USES_MAP="liba:keep libb:keep"
    run "${PRAETORIAN}" --dry-run --migrate-all
    [[ "${output}" == *"liba: blocked"* ]] || false
    run "${PRAETORIAN}" --dry-run --migrate-all --limit 1
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"tool: checks passed"* ]] || false
    [[ "${output}" == *"liba: skipped: --limit reached"* ]] || false
    [[ "${output}" == *"libb: skipped: --limit reached"* ]] || false
    [[ "${output}" == *"--limit 1 reached: the rest of --migrate-all's list is left for next time."* ]] || false

    # Exactly N in the list: nothing left, no "left for next time".
    all_ready solo
    run "${PRAETORIAN}" --dry-run --migrate-all --limit 1
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"solo: checks passed"* ]] || false
    [[ "${output}" != *"reached"* ]] || false
}

@test "--migrate-all --exclude: left out and listed; not in the list → info line; all left out → summary; given with --migrate → migrated; not installed → nothing done" {
    all_ready aaa bbb ccc
    export BREW_NOT_INSTALLED="bbbb"
    run "${PRAETORIAN}" --migrate-all --exclude bbb,jq
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"Left out (--exclude): bbb"* ]] || false
    [[ "${output}" == *"bbb: skipped: excluded"* ]] || false
    [[ "${output}" == *"--exclude jq: not in --migrate-all's list"* ]] || false
    [[ "${output}" == *"2 migrated, 0 blocked, 1 skipped."* ]] || false
    grep -qx 'uninstall --formula aaa' "${BREW_CALLS}"
    run grep -qx 'uninstall --formula bbb' "${BREW_CALLS}"
    [ "${status}" -eq 1 ]

    # The whole list left out: the summary still says so.
    # (New names from here: the stub remembers what was uninstalled.)
    all_ready eee
    run "${PRAETORIAN}" --migrate-all --exclude eee
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"eee: skipped: excluded"* ]] || false
    [[ "${output}" == *"0 migrated, 0 blocked, 1 skipped."* ]] || false

    # Also given with --migrate: left to it, not listed as excluded.
    all_ready fff ggg
    run "${PRAETORIAN}" --migrate fff --migrate-all --exclude fff
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"--exclude fff: also given with --migrate, migrated as asked."* ]] || false
    [[ "${output}" == *"fff: migrated"* ]] || false
    [[ "${output}" != *"fff: skipped"* ]] || false
    [[ "${output}" == *"2 migrated, 0 blocked, 0 skipped."* ]] || false

    # A name that isn't installed: nothing done, --migrate ones included.
    all_ready hhh
    : >"${PORT_CALLS}"
    run "${PRAETORIAN}" --migrate hhh --migrate-all --exclude=bbbb
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"BLOCKED: --exclude names a formula that isn't installed: bbbb"* ]] || false
    run grep -w install "${PORT_CALLS}"
    [ "${status}" -eq 1 ]
    run grep -q '^uninstall' <(grep -w hhh "${BREW_CALLS}")
    [ "${status}" -eq 1 ]
}

@test "unit: --exclude names a tap formula by its short name too" {
    # shellcheck disable=SC2016  # expanded by the inner bash
    run in_praetorian 'MIGRATE_EXCLUDE=(terraform); PLAN_READY=(hashicorp/tap/terraform wget); migrate_exclude_apply; echo "kept: ${PLAN_READY[*]}"; echo "${BATCH_SPECS[*]}: ${BATCH_OUTCOMES[*]}"'
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"kept: wget"* ]] || false
    [[ "${output}" == *"hashicorp/tap/terraform: skipped: excluded"* ]] || false
    [[ "${output}" != *"not in --migrate-all's list"* ]] || false
}

@test "--limit and --exclude: only with --migrate-all, checked values" {
    local args
    for args in "--migrate wget --limit 2" "--exclude wget" "--dry-run --limit=1" \
        "--migrate-all --limit 0" "--migrate-all --limit x" "--migrate-all --limit" \
        "--migrate-all --exclude a=b" "--migrate-all --exclude a,,b" "--migrate-all --exclude a," \
        "--migrate-all --exclude ../x" "--migrate-all --exclude"; do
        echo "args: ${args}" # shown when an assertion below fails
        # shellcheck disable=SC2086  # one word per option
        run "${PRAETORIAN}" ${args}
        [ "${status}" -eq 1 ]
        [[ "${output}" == *"--limit"* || "${output}" == *"--exclude"* ]] || false
    done
    run "${PRAETORIAN}" --migrate-all --exclude $'wget\njq'
    [ "${status}" -eq 1 ]
    run grep -w install "${PORT_CALLS}"
    [ "${status}" -eq 1 ]
}

# --- --migration-report ---------------------------------------------------------------

@test "--migration-report: traps, different homepages and missing binaries shown" {
    export BREW_LEAVES=$'wget\nstep\nfoo\ncurl'
    export PORT_AVAILABLE="wget step step-cli step-ca foo curl"
    export BREW_HOMEPAGES="wget=https://www.gnu.org/software/wget/ foo=https://foo.dev curl=https://curl.se"
    export PORT_INFO="wget=1.0_0,https://www.gnu.org/software/wget/,GPL foo=1.0_0,https://www.kde.org,MIT curl=1.0_0,https://curl.se/,MIT"
    export CURL_PACKAGES="curl-1.0_0.darwin_24.x86_64.tbz2 step-cli-1.0_0.darwin_24.x86_64.tbz2 step-ca-1.0_0.darwin_24.x86_64.tbz2"
    run "${PRAETORIAN}" --migration-report
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"Same name in MacPorts (2)"* ]] || false
    [[ "${output}" == *"- wget [no binary for this Mac: wget]"* ]] || false
    [[ "${output}" == *"- curl"$'\n'* ]] || false
    [[ "${output}" == *"migrates the 1 of them"* ]] || false
    [[ "${output}" == *"Same name, but maybe a different project (1)"* ]] || false
    [[ "${output}" == *"foo (Homebrew: https://foo.dev — MacPorts: https://www.kde.org)"* ]] || false
    [[ "${output}" == *"step → step-cli,step-ca (praetorian --migrate step=step-cli,step-ca)"* ]] || false
    [[ "${output}" == *"4 port(s) checked, 1 without one."* ]] || false
    # Legend: only the notes shown above (no service, no shell file here).
    [[ "${output}" == *"[no binary for this Mac: …] → MacPorts would compile it"* ]] || false
    [[ "${output}" != *"[brew service running]"* ]] || false
    [[ "${output}" != *"[referenced in ~/.zshrc…]"* ]] || false
    run grep -wE 'install|uninstall|selfupdate|select|setrequested' "${PORT_CALLS}"
    [ "${status}" -eq 1 ]
    # Only --migrate asks for a port's directory, when it blocks.
    run grep -q '/$' "${CURL_URLS}"
    [ "${status}" -eq 1 ]
}

# Homepages that differ, the sites asked with consent. foo's homepage
# forwards to its port's; bar's two homepages both lead to a parked page.
homepages_moved_setup() {
    export BREW_LEAVES=$'foo\nbar'
    export PORT_AVAILABLE="foo bar"
    export BREW_HOMEPAGES="foo=https://foo.example.com/ bar=https://bar.dev"
    export PORT_INFO="foo=1.0_0,https://foo.dev/,MIT bar=1.0_0,https://www.kde.org,MIT"
    export CURL_REDIRECTS="https://foo.example.com/=https://foo.dev/ https://bar.dev=https://parked.example/ https://www.kde.org=https://parked.example/"
    export CURL_HOMEPAGE_URLS="${BATS_TEST_TMPDIR}/homepage_urls"
    : >"${CURL_HOMEPAGE_URLS}"
}

# report_answering <answer>: the report as from a terminal, the answer
# read on fd 3 (as prune_confirm does).
report_answering() {
    printf '%s\n' "$1" >"${BATS_TEST_TMPDIR}/answers"
    bash -c "source '${PRAETORIAN}'; check_prerequisites; UNATTENDED=false; exec 3<'${BATS_TEST_TMPDIR}/answers'; migration_report"
}

@test "--migration-report --allow-project-site-requests: a homepage that forwards to the other → same name, noted, not for --migrate-all; two that lead to a third page → still different" {
    homepages_moved_setup
    run "${PRAETORIAN}" --allow-project-site-requests --migration-report
    [ "${status}" -eq 0 ]
    [[ "${output}" != *"[y/N]"* ]] || false
    [[ "${output}" == *"Same name in MacPorts (1)"* ]] || false
    [[ "${output}" == *"- foo (homepage moved: https://foo.example.com/ and https://foo.dev/ lead to the same page)"* ]] || false
    [[ "${output}" != *"migrates the 1 of them"* ]] || false
    [[ "${output}" == *"Same name, but maybe a different project (1)"* ]] || false
    [[ "${output}" == *"bar (Homebrew: https://bar.dev — MacPorts: https://www.kde.org)"* ]] || false
    [[ "${output}" != *"praetorian --allow-project-site-requests --migration-report asks"* ]] || false
    grep -qx 'https://foo.example.com/' "${CURL_HOMEPAGE_URLS}"
}

@test "--migration-report --allow-project-site-requests: a moved homepage with no binary → noted, with the notes' legend" {
    homepages_moved_setup
    export CURL_PACKAGES=""
    run "${PRAETORIAN}" --allow-project-site-requests --migration-report
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"- foo (homepage moved: "*"[no binary for this Mac: foo]"* ]] || false
    [[ "${output}" == *"The [ ] notes will block the migration"* ]] || false
}

@test "--migration-report without a terminal nor --allow-project-site-requests → no question, no request, the option suggested" {
    homepages_moved_setup
    run "${PRAETORIAN}" --migration-report
    [ "${status}" -eq 0 ]
    [[ "${output}" != *"[y/N]"* ]] || false
    [[ "${output}" == *"Same name, but maybe a different project (2)"* ]] || false
    [[ "${output}" == *"praetorian --allow-project-site-requests --migration-report asks the project sites"* ]] || false
    [ ! -s "${CURL_HOMEPAGE_URLS}" ]
}

@test "--migration-report on a terminal: asked once; \"y\" → the sites asked, \"n\" or nothing → none" {
    homepages_moved_setup
    run report_answering y
    [[ "${output}" == *"2 formula(e) have a MacPorts port with the same name but another homepage:"* ]] || false
    [[ "${output}" == *"following up to 5 redirects wherever they lead"* ]] || false
    [ "$(grep -c '\[y/N\]' <<<"${output}")" -eq 1 ]
    [[ "${output}" == *"- foo (homepage moved: "* ]] || false
    [ -s "${CURL_HOMEPAGE_URLS}" ]
    local answer
    for answer in n ""; do
        : >"${CURL_HOMEPAGE_URLS}"
        run report_answering "${answer}"
        [[ "${output}" == *"[y/N]"* ]] || false
        [[ "${output}" == *"Same name, but maybe a different project (2)"* ]] || false
        [ ! -s "${CURL_HOMEPAGE_URLS}" ]
    done
}

@test "--migration-report on a terminal: 11 differing homepages → the first 10 listed and asked, no request for the 11th" {
    local i f leaves="" brew="" port=""
    for ((i = 1; i <= 11; i++)); do
        printf -v f 'f%02d' "${i}"
        leaves+="${f}"$'\n' brew+="${f}=https://${f}.example.com/ " port+="${f}=1.0_0,https://${f}.dev/,MIT "
    done
    export BREW_LEAVES=${leaves%$'\n'} PORT_AVAILABLE=${leaves//$'\n'/ } BREW_HOMEPAGES=${brew% } PORT_INFO=${port% }
    export CURL_HOMEPAGE_URLS="${BATS_TEST_TMPDIR}/homepage_urls"
    : >"${CURL_HOMEPAGE_URLS}"
    run report_answering y
    [[ "${output}" == *"11 formula(e) have a MacPorts port with the same name but another homepage (the first 10):"* ]] || false
    [[ "${output}" == *"      f10   Homebrew: "* ]] || false
    [[ "${output}" != *"      f11   Homebrew: "* ]] || false
    grep -q '^https://f10\.' "${CURL_HOMEPAGE_URLS}"
    run grep -c '^https://f11\.' "${CURL_HOMEPAGE_URLS}"
    [ "${output}" = 0 ]
}

@test "--migration-report --allow-project-site-requests: MacPorts' homepage forwarding to Homebrew's → same name; a forward ending on an error page → still different" {
    export BREW_LEAVES=$'baz\nqux' PORT_AVAILABLE="baz qux"
    export BREW_HOMEPAGES="baz=https://baz.example.com/ qux=https://qux.example.com/"
    export PORT_INFO="baz=1.0_0,https://baz.dev/,MIT qux=1.0_0,https://qux.dev/,MIT"
    export CURL_REDIRECTS="https://baz.dev/=https://baz.example.com/ https://qux.example.com/=https://qux.dev/"
    export CURL_HOMEPAGE_CODES="https://qux.dev/=404"
    run "${PRAETORIAN}" --allow-project-site-requests --migration-report
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"- baz (homepage moved: https://baz.example.com/ and https://baz.dev/ lead to the same page)"* ]] || false
    [[ "${output}" == *"Same name, but maybe a different project (1)"* ]] || false
    [[ "${output}" == *"qux (Homebrew: https://qux.example.com/ — MacPorts: https://qux.dev/)"* ]] || false
}

@test "--migrate: a homepage that forwards to the other → not blocked with --allow-project-site-requests; blocked without, the option suggested; a dry run asks nothing" {
    export BREW_LIST_FILES="/usr/local/Cellar/foo/1.0/bin/foo"
    export PORT_AVAILABLE="foo" PORT_CONTENTS="${PRAETORIAN_PORT_PREFIX}/bin/foo" PORT_FILES="foo=bin/foo"
    export BREW_HOMEPAGES="foo=https://foo.example.com/" PORT_INFO="foo=1.0_0,https://foo.dev/,MIT"
    export CURL_REDIRECTS="https://foo.example.com/=https://foo.dev/"
    export CURL_HOMEPAGE_URLS="${BATS_TEST_TMPDIR}/homepage_urls"
    : >"${CURL_HOMEPAGE_URLS}"
    run "${PRAETORIAN}" --migrate foo
    [ "${status}" -eq 2 ]
    [[ "${output}" == *"BLOCKED: foo may not be the same software as foo"* ]] || false
    [[ "${output}" == *"praetorian --allow-project-site-requests --migrate foo"* ]] || false
    [ ! -s "${CURL_HOMEPAGE_URLS}" ]

    run "${PRAETORIAN}" --dry-run --migrate foo
    [[ "${output}" == *"a real run would offer to ask both project sites whether one forwards to the other"* ]] || false
    [ ! -s "${CURL_HOMEPAGE_URLS}" ]

    run "${PRAETORIAN}" --allow-project-site-requests --migrate foo
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"Same project: foo and foo: one homepage forwards to the other (https://foo.example.com/, https://foo.dev/)"* ]] || false
    [[ "${output}" == *"foo migrated to MacPorts (foo)."* ]] || false
    grep -qx 'https://foo.example.com/' "${CURL_HOMEPAGE_URLS}"
}

@test "--migrate on a terminal: the question says what is asked; \"n\" → blocked, no request" {
    export BREW_LIST_FILES="/usr/local/Cellar/foo/1.0/bin/foo"
    export PORT_AVAILABLE="foo" PORT_FILES="foo=bin/foo"
    export BREW_HOMEPAGES="foo=https://foo.example.com/" PORT_INFO="foo=1.0_0,https://foo.dev/,MIT"
    export CURL_REDIRECTS="https://foo.example.com/=https://foo.dev/"
    export CURL_HOMEPAGE_URLS="${BATS_TEST_TMPDIR}/homepage_urls"
    : >"${CURL_HOMEPAGE_URLS}"
    printf 'n\n' >"${BATS_TEST_TMPDIR}/answers"
    run bash -c "source '${PRAETORIAN}'; parse_args --migrate foo; check_prerequisites; UNATTENDED=false
        exec 3<'${BATS_TEST_TMPDIR}/answers'; migrate_batch"
    [[ "${output}" == *"ask both project sites (one request each, following up to 5 redirects,"* ]] || false
    [[ "${output}" == *"BLOCKED: foo may not be the same software as foo"* ]] || false
    [ ! -s "${CURL_HOMEPAGE_URLS}" ]
}

@test "--migrate-all --allow-project-site-requests: a homepage that only forwards to the other → not taken, no request" {
    export BREW_LEAVES=$'wget\nfoo'
    export BREW_LIST_FILES=$'/usr/local/Cellar/wget/1.25/bin/wget\n/usr/local/Cellar/foo/1.0/bin/foo'
    export PORT_AVAILABLE="wget foo" PORT_FILES="wget=bin/wget foo=bin/foo"
    export BREW_HOMEPAGES="wget=https://www.gnu.org/software/wget/ foo=https://foo.example.com/"
    export PORT_INFO="wget=1.0_0,https://www.gnu.org/software/wget/,GPL foo=1.0_0,https://foo.dev/,MIT"
    export CURL_REDIRECTS="https://foo.example.com/=https://foo.dev/"
    export CURL_HOMEPAGE_URLS="${BATS_TEST_TMPDIR}/homepage_urls"
    : >"${CURL_HOMEPAGE_URLS}"
    run "${PRAETORIAN}" --allow-project-site-requests --migrate-all
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"nothing blocking: wget"* ]] || false
    [[ "${output}" != *"foo: migrated"* ]] || false
    [ ! -s "${CURL_HOMEPAGE_URLS}" ]
}

@test "--migration-report: obsolete same-name port → its replacement, not counted for --migrate-all" {
    export BREW_LEAVES=$'docbook-xsl\nwget'
    export PORT_AVAILABLE="docbook-xsl docbook-xsl-nons wget" PORT_REPLACED_BY="docbook-xsl=docbook-xsl-nons"
    export BREW_HOMEPAGES="docbook-xsl=https://docbook.org/ wget=https://www.gnu.org/software/wget/"
    export PORT_INFO="docbook-xsl=1.79.2_4,http://docbook.org/,MIT wget=1.0_0,https://www.gnu.org/software/wget/,GPL"
    export CURL_PACKAGES="docbook-xsl-nons-1.0_0.darwin_24.x86_64.tbz2 wget-1.0_0.darwin_24.x86_64.tbz2"
    run "${PRAETORIAN}" --migration-report
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"Same name in MacPorts (1)"* ]] || false
    [[ "${output}" == *"docbook-xsl → docbook-xsl-nons (docbook-xsl is obsolete in MacPorts: praetorian --migrate docbook-xsl=docbook-xsl-nons)"* ]] || false
    [[ "${output}" == *"migrates the 1 of them"* ]] || false
    # The replacement's archive is the one checked, not the obsolete port's.
    [[ "${output}" != *"[no binary for this Mac"* ]] || false
    grep -q docbook-xsl-nons "${CURL_URLS}"
    run grep -q "/docbook-xsl/" "${CURL_URLS}"
    [ "${status}" -eq 1 ]
}

@test "--migration-report: obsolete port whose replacement has no binary → noted, with the notes' legend" {
    export BREW_LEAVES=docbook-xsl
    export PORT_AVAILABLE="docbook-xsl docbook-xsl-nons" PORT_REPLACED_BY="docbook-xsl=docbook-xsl-nons"
    export BREW_HOMEPAGES="docbook-xsl=https://docbook.org/" PORT_INFO="docbook-xsl=1.79.2_4,http://docbook.org/,MIT"
    export CURL_PACKAGES=""
    run "${PRAETORIAN}" --migration-report
    [ "${status}" -eq 0 ]
    [[ "${output}" == *"docbook-xsl → docbook-xsl-nons"*"[no binary for this Mac: docbook-xsl-nons]"* ]] || false
    [[ "${output}" == *"The [ ] notes will block the migration"* ]] || false
}

@test "--migration-report: packages.macports.org unreachable → binaries not checked, no note" {
    export BREW_LEAVES=$'wget\ncurl'
    export PORT_AVAILABLE="wget curl" CURL_PACKAGES=offline
    run "${PRAETORIAN}" --migration-report
    [ "${status}" -eq 0 ]
    [[ "${output}" != *"[no binary"* ]] || false
    [[ "${output}" == *"packages.macports.org didn't answer: 1 port(s) not checked"* ]] || false
    [ "$(wc -l <"${CURL_URLS}" | tr -d ' ')" -eq 1 ]
}
