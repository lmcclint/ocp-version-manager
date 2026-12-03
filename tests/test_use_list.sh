#!/usr/bin/env bash
# get flag validation, 'use' with partial installs, and 'list' annotation.
# All offline: flag errors happen before any network call, and use/list only
# touch the local OCP_BIN_DIR (stubbed binaries).
set -u
. "$(dirname "$0")/lib.sh"

export OCP_BIN_DIR="$TESTDIR/bin-dir"
mkdir -p "$OCP_BIN_DIR"

echo "=== get: flag validation (no network) ==="
err="$("$OCP" get --cli-only --installer-only 4.14.1 2>&1)"; assert_re 'mutually exclusive' "$err" "mutually exclusive flags rejected"
err="$("$OCP" get --bogus 4.14.1 2>&1)";                     assert_re 'unknown flag: --bogus' "$err" "unknown flag rejected"
err="$("$OCP" get 2>&1)";                                    assert_re 'usage: ocp get' "$err" "missing ref rejected"
err="$("$OCP" get 4.14.1 4.15.0 2>&1)";                      assert_re 'unexpected argument: 4.15.0' "$err" "extra positional rejected"

echo "=== list: empty ==="
out="$("$OCP" list 2>&1)"; assert_re 'no versions installed' "$out" "empty list message"

echo "=== stub a full + two partial installs ==="
for b in openshift-install oc kubectl; do stub "$OCP_BIN_DIR/$b-4.14.1"; done   # full
for b in oc kubectl; do stub "$OCP_BIN_DIR/$b-4.15.0"; done                     # cli-only
stub "$OCP_BIN_DIR/openshift-install-4.16.0"                                     # installer-only

out="$("$OCP" list 2>&1)"
SZ='[0-9][0-9.]*[A-Z]?'   # du -h size: '4.0K' (GNU + BSD), '0B' (BSD empty)
assert_re "4\.14\.1 +$SZ +\(installer, oc, kubectl\)" "$out" "full install annotated"
assert_re "4\.15\.0 +$SZ +\(oc, kubectl\)"            "$out" "cli-only annotated"
assert_re "4\.16\.0 +$SZ +\(installer\)"              "$out" "installer-only annotated"
assert_re '^Total disk: [0-9]' "$out" "list shows a human-readable total size"

echo "=== use cli-only version: installer symlink unset + warned ==="
out="$("$OCP" use 4.15.0 2>&1)"
assert_re "warning: openshift-install not installed for 4.15.0" "$out" "warns missing installer"
[ -L "$OCP_BIN_DIR/oc" ] && ok "oc symlink created" || bad "oc symlink missing"
[ -e "$OCP_BIN_DIR/openshift-install" ] && bad "openshift-install should be unset" || ok "openshift-install symlink unset"
assert_eq "oc-4.15.0" "$(readlink "$OCP_BIN_DIR/oc")" "oc symlink is relative"

echo "=== active-version falls back to oc (cli-only active) ==="
out="$("$OCP" list 2>&1)"; assert_re '^\* 4\.15\.0' "$out" "active marker on cli-only version"

echo "=== use full version: installer symlink restored ==="
"$OCP" use 4.14.1 >/dev/null 2>&1
[ -L "$OCP_BIN_DIR/openshift-install" ] && ok "openshift-install relinked" || bad "openshift-install not relinked"

echo "=== use nonexistent version errors ==="
err="$("$OCP" use 9.9.9 2>&1)"; assert_re '9.9.9 not installed' "$err" "use missing version errors"
assert_re "see 'ocp list'" "$err" "missing version points at ocp list"

echo "=== use X.Y picks the newest installed X.Y.z, GA over pre-release ==="
for v in 4.17.2 4.17.10 4.17.11-rc.1; do stub "$OCP_BIN_DIR/oc-$v"; done
stub "$OCP_BIN_DIR/oc-4.170.1"   # must not match 4.17
out="$("$OCP" use 4.17 2>&1)"; assert_eq 0 "$?" "use X.Y exits 0"
assert_re "'4\.17' -> 4\.17\.10" "$out" "reports the chosen version"
assert_eq "oc-4.17.10" "$(readlink "$OCP_BIN_DIR/oc")" "X.Y links newest GA patch"

echo "=== use X.Y with only pre-releases falls back to the newest one ==="
for v in 5.0.0-ec.2 5.0.0-rc.1; do stub "$OCP_BIN_DIR/oc-$v"; done
"$OCP" use 5.0 >/dev/null 2>&1
assert_eq "oc-5.0.0-rc.1" "$(readlink "$OCP_BIN_DIR/oc")" "X.Y with only pre-releases links newest"

echo "=== use X.Y with nothing installed points at list/get ==="
err="$("$OCP" use 4.99 2>&1)"; assert_eq 1 "$?" "use uninstalled X.Y fails"
assert_re "no 4\.99\.z installed; see 'ocp list', or run 'ocp get 4\.99'" "$err" "uninstalled X.Y hint"

echo "=== --version lists the active binaries ==="
# Put BIN_DIR first on PATH so nothing on the host shadows the stubs.
"$OCP" use 4.15.0 >/dev/null 2>&1
out="$(PATH="$OCP_BIN_DIR:$PATH" "$OCP" --version 2>&1)"
assert_re '^ocp [0-9]+\.[0-9]+\.[0-9]+$' "$(printf '%s\n' "$out" | head -n1)" "first line is still 'ocp X.Y.Z'"
assert_re '^  oc +4\.15\.0$'            "$out" "oc version shown"
assert_re '^  kubectl +4\.15\.0$'       "$out" "kubectl version shown"
assert_re '^  openshift-install +-$'    "$out" "unset core component shown as -"
assert_no_re 'oc-mirror'                "$out" "unlinked optional component hidden"

stub "$OCP_BIN_DIR/oc-mirror-4.15.0"; "$OCP" use 4.15.0 >/dev/null 2>&1
out="$(PATH="$OCP_BIN_DIR:$PATH" "$OCP" --version 2>&1)"
assert_re '^  oc-mirror +4\.15\.0$'     "$out" "linked optional component shown"

echo "=== --version flags shadowed and foreign links ==="
stub "$TESTDIR/shadow/oc"
out="$(PATH="$TESTDIR/shadow:$OCP_BIN_DIR:$PATH" "$OCP" --version 2>&1)"
assert_re "^  oc +4\.15\.0 \(shadowed by $TESTDIR/shadow/oc\)$" "$out" "PATH shadowing flagged"
stub "$TESTDIR/wrapper"; rm -f "$OCP_BIN_DIR/kubectl"; ln -s "$TESTDIR/wrapper" "$OCP_BIN_DIR/kubectl"
out="$(PATH="$OCP_BIN_DIR:$PATH" "$OCP" --version 2>&1)"
assert_re '^  kubectl +-> .*/wrapper \(not managed by ocp\)$' "$out" "foreign symlink flagged"
rm -f "$OCP_BIN_DIR/kubectl" "$OCP_BIN_DIR/oc-mirror" "$OCP_BIN_DIR/oc-mirror-4.15.0"

echo "=== exit codes are 0 for non-downloading commands ==="
"$OCP" --version >/dev/null 2>&1; assert_eq 0 "$?" "--version exits 0"
"$OCP" list      >/dev/null 2>&1; assert_eq 0 "$?" "list exits 0"
"$OCP" --help    >/dev/null 2>&1; assert_eq 0 "$?" "--help exits 0"

finish
