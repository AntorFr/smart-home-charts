#!/usr/bin/env bash
# Tests du chart transcript : rendu avec les valeurs d'exemple et cas limites (helm seul).
# Usage : tests/transcript-chart.test.sh   (sort non nul au premier échec)
set -u
RACINE=$(cd "$(dirname "$0")/.." && pwd)
CH="$RACINE/charts/transcript"
VAL="$RACINE/tests/valeurs/transcript.yaml"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
fails=0
verifie() { local nom=$1; shift; if "$@"; then echo "ok - $nom"; else echo "not ok - $nom"; fails=$((fails+1)); fi; }
helm repo add smart-home-charts https://antorfr.github.io/smart-home-charts >/dev/null 2>&1
cp -r "$CH" "$TMP/transcript"; CH="$TMP/transcript"
helm dependency build "$CH" >/dev/null 2>&1 || { echo "dépendance common injoignable"; exit 2; }
R="$TMP/rendu.yaml"
helm template t "$CH" -f "$VAL" >"$R" 2>"$TMP/err"; verifie "rendu exemple" test $? -eq 0
g() { grep -Eq -- "$1" "$R"; }
verifie "Deployment" g '^kind: Deployment'
verifie "Recreate" g '^    type: Recreate'
verifie "une réplique" g '^  replicas: 1$'
verifie "sonde vie /healthz 8080" bash -c "grep -A4 livenessProbe '$R' | grep -q 'path: /healthz'"
verifie "sonde dispo /healthz" bash -c "grep -A6 readinessProbe '$R' | grep -q 'path: /healthz'"
verifie "port 8080" g 'containerPort: 8080'
verifie "hostPath données" bash -c "grep -A2 'name: data' '$R' | grep -q 'hostPath' && grep -q 'path: /mnt/data/transcript' '$R'"
verifie "montage données" g 'mountPath: /mnt/data/transcript'
verifie "montage audio" g 'mountPath: /mnt/audio'
verifie "PVC nommé" g 'claimName: transcript-audio-exemple'
verifie "fsGroup 1000" g 'fsGroup: 1000'
verifie "uid 1000" g 'runAsUser: 1000'
verifie "gid 1000" g 'runAsGroup: 1000'
verifie "NODE_ENV production" bash -c "grep -A1 'name: NODE_ENV' '$R' | grep -q 'value: production'"
verifie "Ingress" g '^kind: Ingress'
verifie "ExternalSecret" g '^kind: ExternalSecret'
verifie "secrets servis" bash -c "grep -q 'secretKey: TRANSCRIPT_OIDC_SECRET' '$R' && grep -q 'secretKey: TRANSCRIPT_CLE_SESSION' '$R'"
verifie "pas de secret en clair dans env" bash -c "! grep -A1 'name: TRANSCRIPT_\(OIDC_SECRET\|CLE_SESSION\)' '$R' | grep -q 'value:'"
verifie "imagePullSecrets ghcr-pull" bash -c "grep -A1 imagePullSecrets '$R' | grep -q 'name: ghcr-pull'"
verifie "pas de StorageClass" bash -c "! grep -qi storageClass '$R'"
verifie "dépendance common = dernière publiée" bash -c "helm search repo smart-home-charts/common -o json | grep -q '\"version\":\"'\$(grep -A3 'name: common' '$CH/Chart.yaml' | sed -n 's/.*version: //p')'\"'"
# défaut : pas d'imagePullSecrets quand la valeur est vide
helm template t "$CH" -f "$VAL" --set imagePullSecrets=null >"$TMP/np.yaml" 2>&1
verifie "imagePullSecrets absent si vide" bash -c "! grep -q imagePullSecrets '$TMP/np.yaml'"
# nom du PVC en valeur
helm template t "$CH" -f "$VAL" --set persistence.audio.existingClaim=autre >"$TMP/pvc.yaml" 2>&1
verifie "PVC par valeur" grep -q 'claimName: autre' "$TMP/pvc.yaml"
# aucun domaine dans les défauts
verifie "aucun domaine dans values.yaml" bash -c "! grep -v '^ *#' '$CH/values.yaml' | grep -v ghcr.io | grep -Eq '[a-z0-9-]+\.(fr|com|net|org|io|lan|local)\b'"
# sans store : échec (pas de rendu silencieux)
helm template t "$CH" >"$TMP/def.yaml" 2>&1
verifie "défauts sans store : échec explicite" bash -c "! helm template t '$CH' >/dev/null 2>&1"
# ports : un seul, 8080
verifie "service 8080" g 'port: 8080'
[ "$fails" -eq 0 ]
