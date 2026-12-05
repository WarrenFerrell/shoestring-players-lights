#!/usr/bin/env bash
# Invoked over SSH for deployment, or by the boot service as the workspace user.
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

is_backup_name() {
    local path=$1 suffix
    [[ $path == "$workspace.bak" ]] && return 0
    [[ $path == "$workspace.bak-"* ]] || return 1
    suffix=${path#"$workspace.bak-"}
    # Also recognize the token-only names from earlier deployments.
    [[ $suffix =~ ^([0-9]{8}-[0-9]{6}Z-)?[0-9a-f]{32}$ ]]
}

is_readable_backup() {
    is_backup_name "$1" && [[ -f $1 && ! -L $1 && -r $1 && -s $1 ]]
}

list_backups() {
    local path timestamp
    for path in "$workspace".bak*; do
        is_readable_backup "$path" || continue
        timestamp=$(date -u -r "$path" +'%Y-%m-%dT%H:%M:%S.%NZ') || return 1
        printf '%s\t%s\n' "$timestamp" "${path##*/}"
    done | LC_ALL=C sort -r
}

prune_backups() {
    local cutoff path modified
    case $1 in
        date)
            [[ $2 =~ ^[0-9]{4}-[0-9]{2}-[0-9]{2}$ ]] ||
                fail 'Backup cutoff must be a UTC date in YYYY-MM-DD format.'
            cutoff=$(date -u -d "$2" +%s) || fail 'Invalid backup cutoff date.'
            ;;
        age)
            [[ $2 =~ ^[1-9][0-9]{0,5}$ ]] || fail 'Invalid backup retention in days.'
            cutoff=$(date -u -d "$2 days ago" +%s) || fail 'Could not calculate backup cutoff.'
            ;;
        *) fail 'Invalid backup retention rule.' ;;
    esac
    for path in "$workspace".bak*; do
        is_backup_name "$path" && [[ -f $path && ! -L $path ]] || continue
        modified=$(stat -c %Y -- "$path") || fail "Could not read backup date: $path"
        if (( modified < cutoff )); then
            rm -- "$path" || fail "Could not remove expired backup: $path"
            printf 'Removed expired backup: %s\n' "$path"
        fi
    done
}

save_workspace_backup() {
    local timestamp snapshot backup_hash
    timestamp=$(date -u +'%Y%m%d-%H%M%SZ') || fail 'Could not get the backup date.'
    snapshot="${workspace}.bak-$timestamp-$token"
    # Give the snapshot its own timestamp, rather than inheriting the workspace's mtime.
    cp --preserve=mode -- "$workspace" "$backup_stage" || fail 'Could not copy the Pi workspace for backup.'
    if [[ $action == install ]]; then
        backup_hash=$(digest < "$backup_stage") || fail 'Could not hash the Pi workspace backup.'
        [[ $backup_hash == "$previous_hash" ]] ||
            fail 'Pi workspace changed while taking the backup; nothing installed. Run deployment again.'
    fi
    # Publish only the completed copy, without overwriting an existing snapshot.
    mv -nT -- "$backup_stage" "$snapshot" && [[ ! -e $backup_stage ]] ||
        fail 'Could not finalize the Pi workspace backup.'
    previous_workspace=$snapshot
    printf 'Backup saved: %s\n' "$snapshot"
}

restore_previous_file() {
    cp --preserve=mode,timestamps -- "$previous_workspace" "$restore" &&
        mv -fT -- "$restore" "$workspace"
}

rollback() {
    local status=$?
    trap - EXIT
    trap '' HUP INT TERM
    if [[ $swap_ready == false || -e $stage ]]; then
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
        printf 'Could not roll back the startup workspace. Backup remains at %s.\n' "$previous_workspace" >&2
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
if [[ $action == list || $action == prune ]]; then
    exec 9>>"$lock"
    flock -w 60 9 || fail 'Another operation holds the workspace lock; try again later.'
    if [[ $action == list ]]; then
        (( $# == 0 )) || fail 'Invalid arguments for backup listing.'
        list_backups
    else
        (( $# == 2 )) || fail 'Invalid arguments for backup cleanup.'
        prune_backups "$@"
    fi
    exit 0
fi

token=${1:-}
[[ $token =~ ^[0-9a-f]{32}$ ]] || fail 'Invalid deployment token.'
stage="${directory%/}/.qlc-deploy-${token}.qxw"
backup_stage="${stage}.backup"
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
        (( $# == 2 || $# == 3 )) || fail 'Invalid arguments for workspace restore.'
        set_web_url "$2"
        ;;
    *) fail 'Unknown Pi deployment action.' ;;
esac

exec 9>>"$lock"
flock -n 9 || fail 'Another operation holds the workspace lock; workspace not changed.'
if [[ $action == restore ]]; then
    check_workspace allow-missing
    if (( $# == 3 )); then
        [[ $3 != */* ]] || fail 'Specify a backup filename, not a path.'
        backup="${workspace%/*}/$3"
    else
        backups=$(list_backups) || fail 'Could not list Pi backups.'
        newest=${backups%%$'\n'*}
        [[ -n $newest ]] || fail 'No readable Pi backups; workspace not changed.'
        backup="${workspace%/*}/${newest#*$'\t'}"
    fi
    is_readable_backup "$backup" || fail "No readable Pi backup at $backup; workspace not changed."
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
previous_workspace=''
if [[ $action == restore ]]; then
    cp --preserve=mode,timestamps -- "$backup" "$stage" ||
        fail 'Could not stage the selected backup for restore.'
fi
if [[ -f $workspace ]]; then
    save_workspace_backup
    chmod --reference="$workspace" -- "$stage" || fail 'Could not preserve workspace permissions.'
fi
swap_ready=true
mv -fT -- "$stage" "$workspace" || fail 'Could not replace the startup workspace.'
request_project_load "$workspace" || fail 'QLC+ Web Access could not accept the project reload.'
trap - EXIT HUP INT TERM
if [[ $action == restore ]]; then
    printf 'Startup workspace restored from %s; QLC+ accepted the Web Access reload request. Refresh Web Access to confirm the project loaded.\n' "$backup"
else
    printf 'Startup workspace installed; QLC+ accepted the Web Access reload request. Refresh Web Access to confirm the project loaded.\n'
fi
