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

web_request() {
    local -a options=(-q --noproxy '*' --silent --show-error --fail --connect-timeout 3 --max-time 20)
    local netrc="$HOME/.config/qlc-deploy/web.netrc"
    if [[ -f $netrc ]]; then
        options+=(--netrc-file "$netrc")
    fi
    curl "${options[@]}" "$@"
}

set_web_url() {
    [[ $1 =~ ^[1-9][0-9]{0,4}$ ]] && (( $1 <= 65535 )) ||
        fail 'Invalid QLC+ web port.'
    web_url="http://127.0.0.1:$1"
}

request_project_load() {
    local reply
    # QLC+ 4.14's multipart parser looks for a trailing newline/blank-line
    # sequence, so pad the file part without changing the saved workspace.
    reply=$({ cat -- "$1" && printf '\r\n'; } |
        web_request -H 'Expect:' --form 'qlcprj=@-;filename=workspace.qxw' "$web_url/loadProject") || return 1
    if [[ $reply != *'QLC+API|isProjectLoaded'* ]]; then
        printf 'The web endpoint did not return the QLC+ project-load response.\n' >&2
        return 1
    fi
    "${ctl[@]}" is-active --quiet "$service" &&
        web_request --output /dev/null "$web_url/"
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
    [[ -w $directory ]] || fail 'SSH user must be able to write the workspace directory.'
    if [[ ${1:-} == allow-missing && ! -e $workspace && ! -L $workspace ]]; then
        return
    fi
    [[ -f $workspace && ! -L $workspace ]] ||
        fail "Workspace must be an existing regular file, not a symlink: $workspace"
    [[ -O $workspace ]] || fail 'SSH user must own the workspace.'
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

restore_previous_file() {
    if [[ $action == restore ]]; then
        mv -fT -- "$previous_workspace" "$workspace"
    else
        cp --preserve=mode,timestamps -- "$previous_workspace" "$restore" &&
            mv -fT -- "$restore" "$workspace"
    fi
}

rollback() {
    local status=$?
    trap - EXIT
    trap '' HUP INT TERM
    if [[ $swap_ready == false || -e $stage ]]; then
        # The atomic swap did not happen.
        if [[ $action == restore ]]; then
            rm -f -- "$restore_snapshot" || true
        fi
        exit "$((status == 0 ? 1 : status))"
    fi
    if [[ -z $previous_workspace ]]; then
        printf 'The restored startup file was kept because there was no previous file to roll back to.\n' >&2
    elif restore_previous_file; then
        if request_project_load "$workspace"; then
            printf 'Rolled back the startup workspace and requested its reload through Web Access.\n' >&2
        else
            printf 'Rolled back the startup workspace but could not reload it; check the running project in Web Access.\n' >&2
        fi
    else
        printf 'Could not roll back the startup workspace. Rolling backup remains at %s.\n' "$backup" >&2
        if [[ $action == restore ]]; then
            printf 'The pre-restore file is retained at %s for manual recovery.\n' "$restore_snapshot" >&2
        fi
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
    system) ;;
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

lock="${workspace}.deploy.lock"
token=${1:-}
[[ $token =~ ^[0-9a-f]{32}$ ]] || fail 'Invalid deployment token.'
stage="${directory%/}/.qlc-deploy-${token}.qxw"
backup_stage="${stage}.backup"
restore_snapshot="${stage}.previous"
restore="${stage}.restore"

case $action in
    cleanup)
        (( $# == 1 )) || fail 'Invalid arguments for staging cleanup.'
        # If SSH disconnected during installation, avoid deleting its files
        # while the original command still holds the lock.
        if [[ -f $lock ]]; then
            exec 9>>"$lock"
            flock -w 5 9 || fail "Deployment still holds the lock; staging cleanup skipped: $stage"
        fi
        # A restore snapshot is managed by the transaction and may be needed for manual recovery.
        rm -f -- "$stage" "$backup_stage" "$restore"
        exit 0
        ;;
    install)
        (( $# == 4 )) || fail 'Invalid arguments for workspace installation.'
        previous_hash=$2
        new_hash=$3
        [[ $previous_hash =~ ^[0-9a-f]{64}$ && $new_hash =~ ^[0-9a-f]{64}$ ]] ||
            fail 'Invalid deployment checksum.'
        set_web_url "$4"
        ;;
    restore)
        (( $# == 2 )) || fail 'Invalid arguments for workspace restore.'
        set_web_url "$2"
        ;;
    *) fail 'Unknown Pi deployment action.' ;;
esac

exec 9>>"$lock"
flock -n 9 || fail 'Another operation holds the workspace lock; workspace not changed.'
backup="${workspace}.bak"
if [[ $action == restore ]]; then
    check_workspace allow-missing
    [[ -f $backup && ! -L $backup && -r $backup && -s $backup ]] ||
        fail "No readable rolling backup at $backup; workspace not changed."
else
    check_workspace
    live_hash=$(digest < "$workspace") || fail 'Could not hash the current Pi workspace.'
    [[ $live_hash == "$previous_hash" ]] ||
        fail 'Pi workspace changed since preflight; nothing installed. Run deployment again.'
    [[ -f $stage && ! -L $stage && -O $stage ]] || fail "Invalid staging file: $stage"
    # The laptop's XML helper already reparsed these exact bytes before staging.
    stage_hash=$(digest < "$stage") || fail 'Could not hash the uploaded workspace.'
    [[ $stage_hash == "$new_hash" ]] || fail 'Uploaded file checksum mismatch; nothing installed.'
fi

command -v curl >/dev/null || fail 'Install curl on the Pi to use QLC+ Web Access reload.'
"${ctl[@]}" is-active --quiet "$service" || fail "Start $service before loading a workspace through Web Access."
web_request --output /dev/null "$web_url/" ||
    fail 'QLC+ Web Access is unavailable or denied. Check WebPort, Web Access settings, and credentials; workspace not changed.'

swap_ready=false
trap rollback EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
if [[ $action == restore ]]; then
    previous_workspace=''
    if [[ -f $workspace ]]; then
        cp --preserve=mode,timestamps -- "$workspace" "$restore_snapshot" ||
            fail 'Could not preserve the current workspace for rollback.'
        previous_workspace=$restore_snapshot
    fi
    cp --preserve=mode,timestamps -- "$backup" "$stage" ||
        fail 'Could not stage the rolling backup for restore.'
else
    cp --preserve=mode,timestamps -- "$workspace" "$backup_stage" || fail 'Could not copy the Pi workspace for backup.'
    # Ensure the remote backup matches the version previously saved on the laptop.
    backup_hash=$(digest < "$backup_stage") || fail 'Could not hash the Pi workspace backup.'
    [[ $backup_hash == "$previous_hash" ]] ||
        fail 'Pi workspace changed while taking the backup; nothing installed. Run deployment again.'
    mv -fT -- "$backup_stage" "$backup" || fail 'Could not finalize the Pi workspace backup.'
    printf 'Rolling backup: %s\n' "$backup"
    previous_workspace=$backup
    chmod --reference="$workspace" -- "$stage" || fail 'Could not preserve workspace permissions.'
fi
swap_ready=true
mv -fT -- "$stage" "$workspace" || fail 'Could not replace the startup workspace.'
request_project_load "$workspace" || fail 'QLC+ Web Access could not accept the project reload.'
trap - EXIT HUP INT TERM
if [[ $action == restore ]]; then
    rm -f -- "$restore_snapshot" || printf 'Could not remove temporary pre-restore file: %s\n' "$restore_snapshot" >&2
    printf 'Startup workspace restored from %s; QLC+ accepted the Web Access reload request. Refresh Web Access to confirm the project loaded.\n' "$backup"
else
    printf 'Startup workspace installed; QLC+ accepted the Web Access reload request. Refresh Web Access to confirm the project loaded.\n'
fi
