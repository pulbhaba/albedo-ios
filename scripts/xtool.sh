#!/usr/bin/env bash
# Builds the app with xtool (https://xtool.sh) on Linux or macOS.
#
# xtool merges an Info.plist into the app but does not expand build settings,
# so this script first writes build/xtool/Info.plist from the Debug Info.plist,
# replacing each $(NAME) with its value in Config/Debug.xcconfig (and Config/Overrides.xcconfig, if
# present). Then it runs xtool with the given arguments, for example:
#
#   scripts/xtool.sh dev build --ipa   # build xtool/Albedo.ipa, no device needed
#   scripts/xtool.sh dev               # build, sign and install on a USB device
set -euo pipefail
# Bash 5.2 expands `&` in ${var//pattern/replacement} to the match; take replacements literally.
shopt -u patsub_replacement 2>/dev/null || true

cd "$(dirname "$0")/.."

# Prints the value of a setting from an xcconfig file and the files it includes.
setting() {
    local name=$1 file=$2 value="" line include
    while IFS= read -r line || [[ -n $line ]]; do
        if [[ $line =~ ^#include(\?)?[[:space:]]+\"([^\"]+)\" ]]; then
            include="Config/${BASH_REMATCH[2]}"
            if [[ -f $include ]]; then
                local nested
                nested=$(setting "$name" "$include")
                [[ -n $nested ]] && value=$nested
            elif [[ -z ${BASH_REMATCH[1]} ]]; then
                echo "Missing included file $include" >&2
                exit 1
            fi
        elif [[ $line =~ ^[[:space:]]*${name}[[:space:]]*=[[:space:]]*(.*)$ ]]; then
            value=${BASH_REMATCH[1]%%//*}
            value=${value%"${value##*[![:space:]]}"}
            value=${value//\$()/}
        fi
    done < "$file"
    printf '%s' "$value"
}

mkdir -p build/xtool
plist=$(cat Albedo/Support/Info-Debug.plist)
names=$(grep -oE '\$\([A-Z_]+\)' <<< "$plist" | sort -u | tr -d '$()')
for name in $names; do
    value=$(setting "$name" Config/Debug.xcconfig)
    if [[ -z $value ]]; then
        echo "Config/Debug.xcconfig does not set $name" >&2
        exit 1
    fi
    # Escape XML so a value such as a URL with a query string stays valid plist text.
    value=${value//&/&amp;}
    value=${value//</&lt;}
    value=${value//>/&gt;}
    value=${value//\"/&quot;}
    value=${value//\'/&apos;}
    plist=${plist//"\$($name)"/$value}
done
printf '%s\n' "$plist" > build/xtool/Info.plist

exec xtool "$@"
