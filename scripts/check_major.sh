#!/bin/bash
# ---------------------------------------------------------------------------
# Datei:        scripts/check_major.sh
# Projekt:      RIMPERIO-App
# Autor:        Phydran6
# Version:      2027.01.01.22.40.00
# Beschreibung: Lehnt eine Hauptversion ab, die der Besitzer nicht freigegeben
#               hat (.github/hauptversionen). Läuft in der CI und vor dem Push.
# ---------------------------------------------------------------------------
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

bad=0
check() {  # Name, Schlüssel, Version
    local max
    max=$(sed -n "s/^$2=\([0-9]\{1,3\}\)$/\1/p" .github/hauptversionen)
    if [[ "$3" =~ ^[0-9]{1,3}\.[0-9]+\.[0-9]+$ ]] && [ -n "$max" ] && [ "${3%%.*}" -le "$max" ]; then
        echo "ok    $1 $3 (Hauptversion bis $max erlaubt)"
    else
        echo "::error::$1 ${3:-ohne Version}: Hauptversion nicht freigegeben (.github/hauptversionen: ${max:-fehlt}). Das entscheidet nur der Besitzer, siehe CLAUDE.md."
        bad=1
    fi
}
check "MGMT RIMPERIO" mgmt "$(sed -n -E 's/^version:[[:space:]]*([0-9.]+)(\+.*)?[[:space:]]*$/\1/p' pubspec.yaml)"
check "MDM RIMPERIO" mdm "$(sed -n 's/^version=//p' android-agent/agent.properties)"
exit $bad
