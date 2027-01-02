#!/usr/bin/env bash
# Tests du chart lares : rendu avec les valeurs d'exemple et cas limites (helm seul).
# Usage : tests/lares-chart.test.sh   (sort non nul au premier échec)
set -u
RACINE=$(cd "$(dirname "$0")/.." && pwd)
CH="$RACINE/charts/lares"
VAL="$RACINE/tests/valeurs/lares.yaml"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
fails=0
verifie() { local nom=$1; shift; if "$@"; then echo "ok - $nom"; else echo "not ok - $nom"; fails=$((fails+1)); fi; }
helm repo add smart-home-charts https://antorfr.github.io/smart-home-charts >/dev/null 2>&1
cp -r "$CH" "$TMP/lares"; CH="$TMP/lares"
helm dependency build "$CH" >/dev/null 2>&1 || { echo "dépendance common injoignable"; exit 2; }
R="$TMP/rendu.yaml"
helm template t "$CH" -f "$VAL" >"$R" 2>"$TMP/err"; verifie "rendu exemple" test $? -eq 0
# objet <Kind> <rendu> : le document de ce kind seul
objet() { awk -v k="kind: $1" '/^---/{if(on)printf "%s",d; d="";on=0;next} {d=d $0 "\n"} $0==k{on=1} END{if(on)printf "%s",d}' "$2"; }
objet Deployment "$R" >"$TMP/dep.yaml"
g() { grep -Eq -- "$1" "$TMP/dep.yaml"; }
verifie "une réplique" g '^  replicas: 1$'
verifie "RollingUpdate" g '^    type: RollingUpdate$'
verifie "port 8080" g 'containerPort: 8080$'
for s in liveness readiness startup; do
  verifie "sonde $s /sante 8080" bash -c "grep -A4 '${s}Probe:' '$TMP/dep.yaml' | grep -q 'path: /sante' && grep -A4 '${s}Probe:' '$TMP/dep.yaml' | grep -q 'port: 8080'"
done
verifie "uid 65532" g 'runAsUser: 65532$'
verifie "disque en lecture seule" g 'readOnlyRootFilesystem: true$'
verifie "aucune élévation" g 'allowPrivilegeEscalation: false$'
verifie "capacités retirées" bash -c "grep -A2 'drop:' '$TMP/dep.yaml' | grep -q -- '- ALL'"
verifie "enableServiceLinks false" g 'enableServiceLinks: false$'
verifie "pas de jeton de compte de service" g 'automountServiceAccountToken: false$'
verifie "aucun volume" bash -c "! grep -Eq 'volumes:|volumeMounts:' '$TMP/dep.yaml'"
verifie "imagePullSecrets ghcr-pull" bash -c "grep -A1 imagePullSecrets '$TMP/dep.yaml' | grep -q 'name: ghcr-pull'"
verifie "LARES_OIDC_CLIENT lares" bash -c "grep -A1 'name: LARES_OIDC_CLIENT' '$TMP/dep.yaml' | grep -q 'value: lares$'"
verifie "Ingress sur l'hôte en valeur" grep -q 'host: "me.example.test"' "$R"
objet ExternalSecret "$R" >"$TMP/es.yaml"
verifie "ExternalSecret sert LARES_OIDC_SECRET" grep -q 'secretKey: LARES_OIDC_SECRET' "$TMP/es.yaml"
verifie "propriété client_secret" grep -q 'property: client_secret' "$TMP/es.yaml"
verifie "secret injecté dans le pod" g 'name: t-lares-secrets$'
verifie "pas de secret en clair dans env" bash -c "! grep -q 'name: LARES_OIDC_SECRET' '$TMP/dep.yaml'"
verifie "aucun domaine dans values.yaml" bash -c "! grep -v '^ *#' '$CH/values.yaml' | grep -v ghcr.io | grep -Eq '[a-z0-9-]+\.(fr|com|net|org|io|lan|local)\b'"
verifie "dépendance common = dernière publiée" bash -c "helm search repo smart-home-charts/common -o json | grep -q '\"version\":\"'\$(grep -A3 'name: common' '$CH/Chart.yaml' | sed -n 's/.*version: //p')'\"'"

# LARES_LIENS à l'octet : helm relit le Deployment rendu et sort la variable en base64.
mkdir -p "$TMP/lecteur/templates"
printf 'apiVersion: v2\nname: lecteur\nversion: 0.0.0\n' >"$TMP/lecteur/Chart.yaml"
cat >"$TMP/lecteur/templates/v.yaml" <<'LECTEUR'
{{- range (index (fromYaml .Values.deployment).spec.template.spec.containers 0).env }}
{{- if eq .name "LARES_LIENS" }}
valeur: {{ .value | b64enc | quote }}
{{- end }}
{{- end }}
LECTEUR
# a_l_octet <fichier texte> : la variable rendue est exactement ce fichier
a_l_octet() {
  helm template t "$CH" -f "$VAL" --set-file liens="$1" >"$TMP/l.yaml" 2>"$TMP/err" || return 1
  objet Deployment "$TMP/l.yaml" >"$TMP/ldep.yaml"
  helm template l "$TMP/lecteur" --set-file deployment="$TMP/ldep.yaml" >"$TMP/lu.yaml" 2>"$TMP/err" || return 1
  [ "$(sed -n 's/^valeur: "\(.*\)"$/\1/p' "$TMP/lu.yaml")" = "$(base64 <"$1" | tr -d '\n')" ]
}
cat >"$TMP/liens.txt" <<'TEXTE'
# Commentaire : la liste, « à l'accueil »
nom: "Chez nous"
contact: 'Antor'

liens:
  - titre: Éphémérides {{ .Values.liens }} {{ nope }}
    adresse: https://exemple.test/a?b=1&c=<d>   # fin de ligne
TEXTE
verifie "LARES_LIENS à l'octet (accolades, guillemets, accents, commentaire)" a_l_octet "$TMP/liens.txt"
sed 's/Antor/Antos/' "$TMP/liens.txt" >"$TMP/autre.txt"
printf 'nom: x\n\n\n' >"$TMP/vides.txt"
printf 'nom: x  \n\ttab\r\nfin sans saut' >"$TMP/blancs.txt"
verifie "à l'octet : lignes vides finales" a_l_octet "$TMP/vides.txt"
verifie "à l'octet : blancs, tabulation, CRLF, sans saut final" a_l_octet "$TMP/blancs.txt"
# un caractère changé change le gabarit du pod
gabarit() { helm template t "$CH" -f "$VAL" --set-file liens="$1" | awk '/^---/{d=0} /^kind: Deployment$/{d=1} d&&/^  template:$/{t=1} !d{t=0} t'; }
verifie "gabarit du pod non vide" test -n "$(gabarit "$TMP/liens.txt")"
verifie "un caractère change le gabarit du pod" test "$(gabarit "$TMP/liens.txt")" != "$(gabarit "$TMP/autre.txt")"
# sans magasin : échec explicite
verifie "défauts sans magasin : échec explicite" bash -c "! helm template t '$CH' >/dev/null 2>&1"
[ "$fails" -eq 0 ]
