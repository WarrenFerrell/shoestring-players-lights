#!/usr/bin/env bash
# Invoked by the laptop over SSH. Never run this script through sudo.
set -euo pipefail

fail() {
    printf '%s\n' "$*" >&2
    exit 1
}

digest() {
    local result
    result=$(sha256sum) || return 1
    printf '%s' "${result%% *}"
}

change_service() {
    case $scope in
        user) "${ctl[@]}" "$1" "$service" ;;
        system-polkit) "${ctl[@]}" --no-ask-password "$1" "$service" ;;
        system-noninteractive) sudo -n "${ctl[@]}" "$1" "$service" ;;
        # The script itself is piped into bash; sudo needs the SSH terminal.
        system) sudo "${ctl[@]}" "$1" "$service" </dev/tty ;;
    esac
}

check_workspace() {
    local state command pattern
    state=$("${ctl[@]}" show "$service" --property=LoadState --value) ||
        fail "Could not read service state: $service"
    [[ $state == loaded ]] || fail "Service not found: $service"
    command=$("${ctl[@]}" show "$service" --property=ExecStart --value) ||
        fail "Could not read ExecStart for $service."
    # The validated path has no regex metacharacters except literal dots.
    pattern="(^|[[:space:]])(-o|--open)(=|[[:space:]]+)[\"']?${workspace//./\\.}([\"'[:space:];}]|$)"
    [[ $command =~ $pattern ]] ||
        fail "Service ExecStart must explicitly open $workspace with -o or --open. Actual ExecStart: $command"
    [[ -f $workspace && ! -L $workspace ]] ||
        fail "Workspace must be an existing regular file, not a symlink: $workspace"
    [[ -O $workspace && -w $directory ]] ||
        fail 'SSH user must own the workspace and be able to write its directory.'
}

inspect_artnet_address() {
    local ssh_address=${1#::ffff:} ssh_device='' device family cidr address
    local ipv4_pattern='^([0-9]{1,3}\.){3}[0-9]{1,3}$'
    local -a addresses=() on_ssh_device=()
    artnet_address=''
    ipv4_candidates=''
    if [[ $ssh_address =~ $ipv4_pattern && $ssh_address != 127.* && $ssh_address != 0.0.0.0 ]]; then
        artnet_address=$ssh_address
        return
    fi
    # A scoped IPv6 address (for example fe80::1%eth0) identifies the SSH interface.
    if [[ $ssh_address == *%* ]]; then
        ssh_device=${ssh_address##*%}
    fi
    while read -r _ device family cidr _; do
        address=${cidr%%/*}
        [[ $family == inet && $address =~ $ipv4_pattern ]] || continue
        [[ " ${addresses[*]} " == *" $address "* ]] || addresses+=("$address")
        if [[ ${device%%@*} == "$ssh_device" && " ${on_ssh_device[*]} " != *" $address "* ]]; then
            on_ssh_device+=("$address")
        fi
    done < <(ip -o -4 addr show up scope global 2>/dev/null)
    if (( ${#on_ssh_device[@]} == 1 )); then
        artnet_address=${on_ssh_device[0]}
    elif (( ${#addresses[@]} == 1 )); then
        artnet_address=${addresses[0]}
    fi
    for address in "${addresses[@]}"; do
        ipv4_candidates+="${ipv4_candidates:+,}\"${address}\""
    done
}

rollback() {
    local status=$?
    trap - EXIT
    trap '' HUP INT TERM
    change_service stop || true
    if cp --preserve=mode,timestamps -- "$backup" "$restore" &&
        mv -fT -- "$restore" "$workspace"; then
        if change_service restart; then
            printf 'Deployment failed. Restored the previous workspace and restarted %s.\n' "$service" >&2
        else
            printf 'Restored the previous workspace, but could not restart %s.\n' "$service" >&2
        fi
    else
        printf 'Could not restore the previous workspace. Backup retained at %s.\n' "$backup" >&2
    fi
    exit "$((status == 0 ? 1 : status))"
}

(( $# >= 4 )) || fail 'Missing Pi deployment arguments.'
action=$1
workspace=$2
service=$3
scope=$4
shift 4
[[ $workspace =~ ^/[A-Za-z0-9_./-]+\.qxw$ && $workspace != */../* ]] ||
    fail 'Invalid remote workspace path.'
[[ $service =~ ^[A-Za-z0-9_@.][A-Za-z0-9_@.-]*$ ]] || fail 'Invalid service name.'
directory=$(dirname -- "$workspace")
ctl=(systemctl)
case $scope in
    user) ctl+=(--user) ;;
    system|system-polkit|system-noninteractive) ;;
    *) fail 'Invalid service scope.' ;;
esac

if [[ $action == inspect ]]; then
    (( $# == 0 )) || fail 'Invalid arguments for workspace inspection.'
    check_workspace
    # Hash the bytes represented by the payload, not a second read of a
    # workspace that QLC+ may be saving.
    payload=$(base64 -w 0 -- "$workspace") || fail 'Could not read the saved Pi workspace.'
    hash=$(printf '%s' "$payload" | base64 -d | digest) || fail 'Could not hash the saved Pi workspace.'
    read -r _ _ server_address server_port extra <<< "${SSH_CONNECTION:-}"
    if [[ -z $server_port || -n $extra || ! $server_address =~ ^[A-Za-z0-9:.%_-]+$ ]]; then
        server_address=''
    fi
    inspect_artnet_address "$server_address"
    printf '{"workspace":"%s","sha256":"%s","interface":"%s","ipv4_candidates":[%s]}\n' \
        "$payload" "$hash" "$artnet_address" "$ipv4_candidates"
    exit 0
fi

token=${1:-}
[[ $token =~ ^[0-9a-f]{32}$ ]] || fail 'Invalid deployment token.'
stage="${directory%/}/.qlc-deploy-${token}.qxw"
backup_stage="${stage}.backup"
restore="${stage}.restore"
lock="${workspace}.deploy.lock"

case $action in
    cleanup)
        (( $# == 1 )) || fail 'Invalid arguments for staging cleanup.'
        # If SSH disconnected during installation, avoid deleting its files
        # while the original command still holds the lock.
        if [[ -f $lock ]]; then
            exec 9>>"$lock"
            flock -w 5 9 || fail "Deployment still holds the lock; staging cleanup skipped: $stage"
        fi
        rm -f -- "$stage" "$backup_stage" "$restore"
        exit 0
        ;;
    install)
        (( $# == 3 )) || fail 'Invalid arguments for workspace installation.'
        [[ $scope != system || -t 1 ]] ||
            fail 'Interactive sudo needs an SSH terminal. Run from a terminal or set SudoNonInteractive in Settings.psd1.'
        previous_hash=$2
        new_hash=$3
        [[ $previous_hash =~ ^[0-9a-f]{64}$ && $new_hash =~ ^[0-9a-f]{64}$ ]] ||
            fail 'Invalid deployment checksum.'
        ;;
    *) fail 'Unknown Pi deployment action.' ;;
esac

check_workspace
exec 9>>"$lock"
flock -n 9 || fail 'Another deployment holds the workspace lock; nothing installed.'
live_hash=$(digest < "$workspace") || fail 'Could not hash the current Pi workspace.'
[[ $live_hash == "$previous_hash" ]] ||
    fail 'Pi workspace changed since preflight; nothing installed. Run deployment again.'
[[ -f $stage && ! -L $stage && -O $stage ]] || fail "Invalid staging file: $stage"
# The laptop's XML helper already reparsed these exact bytes before staging.
stage_hash=$(digest < "$stage") || fail 'Could not hash the uploaded workspace.'
[[ $stage_hash == "$new_hash" ]] || fail 'Uploaded file checksum mismatch; nothing installed.'

backup="${workspace}.bak"
cp --preserve=mode,timestamps -- "$workspace" "$backup_stage" || fail 'Could not copy the Pi workspace for backup.'
# Ensure the local snapshot and the Pi's rollback backup are identical even
# if QLC+ saves the live workspace between the earlier hash check and this copy.
backup_hash=$(digest < "$backup_stage") || fail 'Could not hash the Pi workspace backup.'
[[ $backup_hash == "$previous_hash" ]] ||
    fail 'Pi workspace changed while taking the backup; nothing installed. Run deployment again.'
mv -fT -- "$backup_stage" "$backup" || fail 'Could not finalize the Pi workspace backup.'
printf 'Rolling backup: %s\n' "$backup"
# Stop before swapping so an exiting process cannot overwrite the new file.
if ! change_service stop; then
    printf 'Could not stop %s; the workspace was not replaced.\n' "$service" >&2
    if [[ $scope == system-noninteractive ]]; then
        printf 'For a system service, check passwordless sudo for stop and restart of this unit. See README.md.\n' >&2
    elif [[ $scope == system-polkit ]]; then
        printf 'Check that the Pi has a polkit rule allowing this SSH user to stop and restart this unit. See README.md.\n' >&2
    fi
    exit 1
fi

trap rollback EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
chmod --reference="$workspace" -- "$stage" || fail 'Could not preserve workspace permissions.'
mv -fT -- "$stage" "$workspace" || fail 'Could not install the staged workspace.'
change_service restart || fail "Could not restart $service."
sleep 3
"${ctl[@]}" is-active --quiet "$service" || fail "$service did not remain active after restarting."
trap - EXIT HUP INT TERM
printf 'Workspace installed; service is active. Check the lights in QLC+.\n'
