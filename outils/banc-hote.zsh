# Choix de l'hôte des bancs, commun à outils/distant.sh et outils/distant-maj.sh (à charger par `source`).
# choisir_hote [--sans-vm] : remplit `hote` (alias SSH) et `genre` (mini, vm ou autre) avec l'outil commun
# `choisir-hote` du guide des apps Swift (décisions Q52 à Q54), puis vérifie que l'hôte est prêt (preparer_hote).
# Alias SSH du second Mac : SUPERDOWN_BANC_HOTE, ou la première ligne de outils/banc-hote.local (non versionné) ;
# l'adresse de la VM vient des réglages du guide (outils/vm/vm-env). Forcer : BANC_HOTE=vm ou BANC_HOTE=mini.
choisir_hote() {
    local guide=${GUIDE_APPS_SWIFT:-$HOME/Documents/Code/GuideAppsSwift}
    local outil=$guide/outils/banc-hote/choisir-hote
    [[ -x $outil ]] || { echo "Outil choisir-hote introuvable ($outil) : GUIDE_APPS_SWIFT = dossier du guide des apps Swift."; exit 1; }
    local mini=${SUPERDOWN_BANC_HOTE:-$(head -1 outils/banc-hote.local 2>/dev/null || true)}
    local choix
    choix=$($outil --app SuperDown "$@" ${mini:+"$mini"}) || exit $?
    hote=${choix% *}; genre=${choix##* }
    echo "== Hôte des bancs : $hote ($genre)"
    preparer_hote
}
# preparer_hote : l'hôte `hote` répond, sa session n'est pas verrouillée, banc-verrou y est installé.
preparer_hote() {
    ssh -o ConnectTimeout=5 $hote "caffeinate -u -t 2" || { echo "$hote ne répond pas (VM éteinte ?)."; exit 1; }
    if ssh $hote "ioreg -n Root -d1 | grep -q '\"CGSSessionScreenIsLocked\"=Yes'"; then
        echo "Session de $hote verrouillée : la déverrouiller (Partage d'écran ou écran de la VM), puis relancer."; exit 1
    fi
    ssh $hote "test -x ~/.local/bin/banc-verrou" || {
        echo "banc-verrou absent de $hote (~/.local/bin) : l'installer, voir le chapitre 7 du guide des apps Swift."; exit 1; }
}
