#!/usr/bin/env bash
# Offline integration test for the Pi helper. Run with Bash and GNU tools.
set -euo pipefail

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export TEST_WORKSPACE="$tmp/Aladdin.qxw"
export PATH="$tmp/bin:$PATH"
mkdir -- "$tmp/bin"

cat >"$tmp/bin/systemctl" <<'EOF'
#!/usr/bin/env bash
case "$*" in
    *LoadState*) printf '%s\n' loaded ;;
    *ExecStart*) printf '/usr/bin/qlcplus -w -o %s ;\n' "$TEST_WORKSPACE" ;;
    *is-active*) exit 0 ;;
    *) exit 1 ;;
esac
EOF
cat >"$tmp/bin/curl" <<'EOF'
#!/usr/bin/env bash
if [[ ${@: -1} == */loadProject ]]; then
    content=$(cat)
    if [[ -n ${FAIL_CONTENT:-} && $content == "$FAIL_CONTENT"$'\r' ]]; then
        exit 22
    fi
    printf 'QLC+API|isProjectLoaded\n'
fi
EOF
chmod +x -- "$tmp/bin/systemctl" "$tmp/bin/curl"

fail_test() {
    printf 'TEST FAILED: %s\n' "$*" >&2
    exit 1
}

call_helper() {
    local action=$1
    shift
    bash "$repo/qlc_deploy/pi-deploy.sh" "$action" "$TEST_WORKSPACE" qlcplus.service system "$@"
}

sha() {
    local result
    result=$(sha256sum <"$1")
    printf '%s\n' "${result%% *}"
}

install() {
    local token=$1 content=$2 stage="$tmp/.qlc-deploy-$1.qxw"
    local status=0
    printf '%s' "$content" >"$stage"
    call_helper install "$token" "$(sha "$TEST_WORKSPACE")" "$(sha "$stage")" 9999 || status=$?
    call_helper cleanup "$token"
    return "$status"
}

snapshot() {
    local files=("$TEST_WORKSPACE".bak-*-"$1")
    [[ ${#files[@]} == 1 && -f ${files[0]} ]] || fail_test "missing or duplicate dated backup for $1"
    printf '%s\n' "${files[0]}"
}

assert_content() {
    [[ $(<"$1") == "$2" ]] || fail_test "unexpected content in $1"
}

token1=11111111111111111111111111111111
token2=22222222222222222222222222222222
token3=33333333333333333333333333333333
token4=44444444444444444444444444444444
token5=55555555555555555555555555555555
token6=66666666666666666666666666666666
token7=77777777777777777777777777777777

printf 'original show' >"$TEST_WORKSPACE"
touch -d '2019-01-01 UTC' -- "$TEST_WORKSPACE"
[[ -z $(call_helper list) ]] || fail_test 'listing should be empty initially'
install "$token1" 'first edit'
install "$token2" 'second edit'
first=$(snapshot "$token1")
second=$(snapshot "$token2")
assert_content "$first" 'original show'
assert_content "$second" 'first edit'
assert_content "$TEST_WORKSPACE" 'second edit'
[[ $(stat -c %Y -- "$first") -gt $(date -u -d '2019-01-01' +%s) ]] ||
    fail_test 'snapshot inherited the workspace date'

listed=$(call_helper list)
[[ $listed == *"${first##*/}"* && $listed == *"${second##*/}"* ]] || fail_test 'listing omitted a backup'
call_helper restore "$token3" 9999
call_helper cleanup "$token3"
assert_content "$TEST_WORKSPACE" 'first edit'
assert_content "$(snapshot "$token3")" 'second edit'

call_helper restore "$token4" 9999 "${first##*/}"
call_helper cleanup "$token4"
assert_content "$TEST_WORKSPACE" 'original show'
assert_content "$(snapshot "$token4")" 'first edit'
assert_content "$first" 'original show'

if FAIL_CONTENT='rejected edit' install "$token5" 'rejected edit'; then
    fail_test 'a web reload rejection should fail the deployment'
fi
assert_content "$TEST_WORKSPACE" 'original show'
assert_content "$(snapshot "$token5")" 'original show'
if FAIL_CONTENT='first edit' call_helper restore "$token6" 9999 "${second##*/}"; then
    fail_test 'a web reload rejection should fail the restore'
fi
call_helper cleanup "$token6"
assert_content "$TEST_WORKSPACE" 'original show'
assert_content "$(snapshot "$token6")" 'original show'

legacy="$TEST_WORKSPACE.bak"
legacy_token="$TEST_WORKSPACE.bak-88888888888888888888888888888888"
symlink="$TEST_WORKSPACE.bak-99999999999999999999999999999999"
unrelated="$TEST_WORKSPACE.bak-not-managed"
printf 'legacy show' >"$legacy"
printf 'token-only copy' >"$legacy_token"
printf 'unrelated' >"$unrelated"
ln -s -- "$first" "$symlink"
touch -d '2020-01-01 00:00:00 UTC' -- "$second"
touch -d '2019-12-31 23:59:59 UTC' -- "$first" "$legacy_token" "$unrelated" "$TEST_WORKSPACE"
touch -d '2020-01-02 UTC' -- "$legacy"
if call_helper prune date '2020-02-31'; then
    fail_test 'an invalid retention rule must fail'
fi
[[ -f $first ]] || fail_test 'invalid retention deleted a backup'
call_helper prune date '2020-01-01'
[[ ! -e $first && ! -e $legacy_token && -f $second && -f $legacy && -L $symlink && -f $unrelated ]] ||
    fail_test 'fixed cutoff did not keep or remove the correct files'
assert_content "$TEST_WORKSPACE" 'original show'

call_helper prune age 30
[[ ! -e $second && ! -e $legacy ]] || fail_test 'rolling retention left an expired backup'
assert_content "$(snapshot "$token6")" 'original show'

# A missing startup file can still be restored without inventing a backup of it.
printf 'previously saved workspace' >"$legacy"
rm -- "$TEST_WORKSPACE"
call_helper restore "$token7" 9999 "${legacy##*/}"
call_helper cleanup "$token7"
assert_content "$TEST_WORKSPACE" 'previously saved workspace'
if compgen -G "$TEST_WORKSPACE.bak-*-$token7" >/dev/null; then
    fail_test 'created a backup for a missing workspace'
fi
printf 'Pi backup tests passed.\n'
