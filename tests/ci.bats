#!/usr/bin/env bats
#
# Tests of what protects the project: the scripts of
# .github/workflows/quality.yml (which jobs run, what the quality-gate
# lets through) and the rules the test files follow so that a failing
# assertion fails its test.
#
# shellcheck disable=SC2030,SC2031

setup() {
    ROOT="${BATS_TEST_DIRNAME}/.."
    WORKFLOW="${ROOT}/.github/workflows/quality.yml"
}

# step_script <step name>: the "run: |" script of a step of the workflow.
step_script() {
    awk -v name="name: $1" '
        index($0, name) && substr($0, length($0) - length(name) + 1) == name { step = 1; next }
        step && /^        run: \|$/ { run = 1; next }
        run && /^          / { print substr($0, 11); next }
        run && /^$/ { print ""; next }
        run { exit }
    ' "${WORKFLOW}"
}

# gate <changes> <docs> <lint> <workflows> <linux> <macos> <code> <workflows changed>
gate() {
    CHANGES_RES=$1 DOCS_RES=$2 LINT_RES=$3 WORKFLOWS_RES=$4 TESTS_LINUX_RES=$5 TESTS_MACOS_RES=$6 \
        CODE=$7 WORKFLOWS=$8 bash -e -c "$(step_script "Evaluate check results")"
}

# detect <changed files, one per line>: what detect-changes outputs, on
# one line. git is a fake that lists these files.
detect() {
    local bin="${BATS_TEST_TMPDIR}/bin"
    mkdir -p "${bin}"
    # shellcheck disable=SC2016  # expanded by the fake git
    printf '#!/bin/sh\nprintf "%%s" "${CHANGED}"\n' >"${bin}/git"
    chmod +x "${bin}/git"
    : >"${BATS_TEST_TMPDIR}/output"
    CHANGED=$1 PATH="${bin}:${PATH}" EVENT_NAME=pull_request BASE_REF=main \
        GITHUB_OUTPUT="${BATS_TEST_TMPDIR}/output" bash -e -c "$(step_script "Check modified files")" >/dev/null
    paste -s -d ' ' "${BATS_TEST_TMPDIR}/output"
}

@test "quality-gate: every job passed, or was skipped with nothing to check → passes" {
    run gate success success success success success success true true
    [ "${status}" -eq 0 ]
    run gate success success success skipped success success true false
    [ "${status}" -eq 0 ]
    run gate success success skipped skipped skipped skipped false false
    [ "${status}" -eq 0 ]
}

@test "quality-gate: any job that failed, was cancelled, skipped or has no result → fails" {
    local bad i
    local -a results
    for bad in failure cancelled skipped ""; do
        for i in 0 1 2 3 4 5; do
            results=(success success success success success success)
            results[i]=${bad}
            run gate "${results[@]}" true true
            [ "${status}" -eq 1 ]
            [[ "${output}" == *"${bad:-no result}, it had to succeed."* ]] || false
        done
    done
}

@test "quality-gate: a failure counts even in a job that had nothing to check; no detect-changes output → fails" {
    run gate success success skipped skipped failure skipped false false
    [ "${status}" -eq 1 ]
    run gate success success skipped skipped skipped skipped "" ""
    [ "${status}" -eq 1 ]
}

@test "quality-gate: waits for every job of the workflow" {
    local jobs needs
    jobs=$(sed -n '/^jobs:/,$p' "${WORKFLOW}" | sed -nE 's/^  ([a-z0-9-]+):$/\1/p' | grep -vx quality-gate | sort)
    needs=$(sed -nE 's/^    needs: \[(.*)\]$/\1/p' "${WORKFLOW}" | tr -d ' ' | tr ',' '\n' | sort)
    [ -n "${jobs}" ]
    [ "${jobs}" = "${needs}" ]
}

@test "detect-changes: code, tests, ci/ or the workflow → the tests run; documentation alone → they don't" {
    local f
    for f in praetorian praetorian-schedule praetorian-sudo-setup lib/brew.sh ci/check tests/stubs/brew; do
        [ "$(detect "${f}")" = "code=true workflows=false" ]
    done
    [ "$(detect .github/workflows/quality.yml)" = "code=true workflows=true" ]
    [ "$(detect $'README.md\nCHANGELOG.md')" = "code=false workflows=false" ]
    [ "$(detect $'README.md\nlib/ui.sh')" = "code=true workflows=false" ]
    # Nothing found (first commit, git diff failing): everything runs.
    [ "$(detect "")" = "code=true workflows=true" ]
}

# Under macOS's bash 3.2, a failing [[ ]] or (( )) that isn't the last
# command doesn't fail the test; "! command" doesn't either, in any bash.
@test "test files: every [[ ]] and (( )) assertion ends with || false, no bare \"! command\"" {
    local bad
    bad=$(awk '
        /^@test / { test = 1 }
        /^}/ { test = 0; heredoc = "" }
        heredoc != "" { if ($1 == heredoc) heredoc = ""; next }
        match($0, /<<-?.?[A-Z]+/) && !/<<</ { heredoc = substr($0, RSTART, RLENGTH); gsub(/[^A-Z]/, "", heredoc) }
        !test { next }
        # The end of the test, also when it spans several lines.
        / \]\]( *#.*)?$/ || /^ *\(\(.*\)\)( *#.*)?$/ { print FILENAME ":" FNR ": " $0 }
        /^ *! / { print FILENAME ":" FNR ": " $0 }
    ' "${ROOT}"/tests/*.bats)
    echo "${bad}"
    [ -z "${bad}" ]
}

@test "test files: no test name used twice in a file, no focused test" {
    local f
    for f in "${ROOT}"/tests/*.bats; do
        run bash -c "sed -n 's/^@test //p' \"\$1\" | sort | uniq -d" _ "${f}"
        [ "${output}" = "" ]
    done
    # Split, or this very line would be found.
    run grep -l "bats:""focus" "${ROOT}"/tests/*.bats
    [ "${output}" = "" ]
}
