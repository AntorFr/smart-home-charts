#!/usr/bin/env bash
# Tests du chart lares écrits depuis le critère de sortie (revue) : textes de liens hostiles,
# secret jamais en clair, aucun domaine dans les défauts. helm seul ; hors suite attestée.
# Usage : tests/lares-chart-critere.test.sh   (sort non nul au premier échec)
set -u
RACINE=$(cd "$(dirname "$0")/.." && pwd)
VAL="$RACINE/tests/valeurs/lares.yaml"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
fails=0
verifie() { local nom=$1; shift; if "$@"; then echo "ok - $nom"; else echo "not ok - $nom"; fails=$((fails+1)); fi; }
helm repo add smart-home-charts https://antorfr.github.io/smart-home-charts >/dev/null 2>&1
cp -r "$RACINE/charts/lares" "$TMP/lares"; CH="$TMP/lares"
helm dependency build "$CH" >/dev/null 2>&1 || { echo "dépendance common injoignable"; exit 2; }

# objet <Kind> <rendu> : le document de ce kind seul
objet() { awk -v k="kind: $1" '/^---$/{if(on)printf "%s",d; d="";on=0;next} {d=d $0 "\n"} $0==k{on=1} END{if(on)printf "%s",d}' "$2"; }

# La variable est relue comme un manifeste (fromYaml) et sortie en base64.
mkdir -p "$TMP/lecteur/templates"
printf 'apiVersion: v2\nname: lecteur\nversion: 0.0.0\n' >"$TMP/lecteur/Chart.yaml"
cat >"$TMP/lecteur/templates/v.yaml" <<'LECTEUR'
{{- range (index (fromYaml .Values.deployment).spec.template.spec.containers 0).env }}
{{- if eq .name "LARES_LIENS" }}
valeur: {{ .value | b64enc | quote }}
{{- end }}
{{- end }}
LECTEUR
# a_l_octet <format printf> : LARES_LIENS est exactement ce texte
a_l_octet() {
  printf -- "$1" >"$TMP/t.txt"
  helm template t "$CH" -f "$VAL" --set-file liens="$TMP/t.txt" >"$TMP/l.yaml" || return 1
  objet Deployment "$TMP/l.yaml" >"$TMP/ldep.yaml"
  helm template l "$TMP/lecteur" --set-file deployment="$TMP/ldep.yaml" >"$TMP/lu.yaml" || return 1
  grep -qx "valeur: \"$(base64 -w0 "$TMP/t.txt")\"" "$TMP/lu.yaml"
}
verifie "à l'octet : texte qui commence par des blancs" a_l_octet '   nom: x\ncontact: y\n'
verifie "à l'octet : texte qui commence par une ligne vide" a_l_octet '\n\nnom: x\n'
verifie "à l'octet : tabulation en tête" a_l_octet '\tnom: x\n'
verifie "à l'octet : séparateurs de documents YAML" a_l_octet '---\nnom: x\n---\nkind: Secret\n...\n'
# U+0085 (rendu en espace) et U+2028 suivi d'un saut de ligne (rendu en échec) ne sont pas affirmés :
# limite de l'aller-retour YAML de common, hors des caractères que nomme le critère.
verifie "à l'octet : emoji et marque d'ordre des octets" a_l_octet 'nom: \xf0\x9f\x8f\xa0 a\xef\xbb\xbfb\n'
verifie "à l'octet : texte qui ressemble à un booléen" a_l_octet 'true'
verifie "à l'octet : gabarit seul, accolades non évaluées" a_l_octet '{{ .Values.env }}'

# Valeurs d'exemple : le secret vient du coffre et n'est en clair nulle part.
R="$TMP/rendu.yaml"
helm template t "$CH" -f "$VAL" >"$R"
verifie "un seul ExternalSecret" test "$(grep -c '^kind: ExternalSecret$' "$R")" -eq 1
verifie "aucun Secret écrit par le chart" bash -c "! grep -qx 'kind: Secret' '$R'"
verifie "LARES_OIDC_SECRET : une seule mention, la clé de l'ExternalSecret" \
  test "$(grep 'LARES_OIDC_SECRET' "$R" | sed 's/^ *//')" = "- secretKey: LARES_OIDC_SECRET"
# le Secret servi est celui que le conteneur lit
cible=$(objet ExternalSecret "$R" | awk '/^  target:/{t=1} t&&$1=="name:"{print $2; exit}')
lu=$(objet Deployment "$R" | awk '/secretRef:/{s=1;next} s&&$1=="name:"{print $2; exit}')
verifie "le conteneur lit le Secret de l'ExternalSecret" test -n "$cible" -a "$cible" = "$lu"

# Défauts : le magasin et le chemin seuls posés, rien d'autre ne nomme un hôte.
D="$TMP/defauts.yaml"
helm template t "$CH" --set externalSecrets.store=m --set externalSecrets.data.LARES_OIDC_SECRET.key=c >"$D"
verifie "défauts : rendu" test -s "$D"
verifie "défauts : aucun hôte d'Ingress" bash -c "! grep -Eq 'host:' '$D'"
for v in LARES_ADRESSE LARES_OIDC_EMETTEUR; do
  verifie "défauts : $v vide" bash -c "grep -A1 'name: $v\$' '$D' | grep -q 'value: \"\"\$'"
done

# Le nominal du critère, avec les valeurs d'exemple.
TEXTE='# Un commentaire\nnom: "Chez nous"\ncontact: '\''Antor'\''\nliens:\n  - titre: Éphémérides {{ nope }}\n'
verifie "critère : accolades doubles, guillemets, accents, commentaire à l'octet" a_l_octet "$TEXTE"
objet Deployment "$R" >"$TMP/dep.yaml"
# gabarit <texte> : le gabarit du pod rendu avec cette liste
gabarit() { helm template t "$CH" -f "$VAL" --set-string liens="$1" >"$TMP/g.yaml" && objet Deployment "$TMP/g.yaml" | sed -n '/^  template:$/,$p'; }
un=$(gabarit 'nom: Chez nous'); deux=$(gabarit 'nom: Chez nouz')
verifie "un caractère changé change le gabarit du pod" test -n "$un" -a -n "$deux" -a "$un" != "$deux"
g() { grep -qx -- "$1" "$TMP/dep.yaml"; }
verifie "un exemplaire" g '  replicas: 1'
verifie "RollingUpdate" g '    type: RollingUpdate'
verifie "utilisateur 65532" g '            runAsUser: 65532'
verifie "disque en lecture seule" g '            readOnlyRootFilesystem: true'
for s in liveness readiness startup; do
  sonde=$(awk -v s="          ${s}Probe:" '$0==s{on=1;next} on&&!/^            /{on=0} on' "$TMP/dep.yaml")
  verifie "sonde $s : /sante, port 8080" test "$(printf '%s\n' "$sonde" | grep -cxE ' +(path: /sante|port: 8080)')" -eq 2
done
verifie "le conteneur écoute sur 8080" g '              containerPort: 8080'
[ "$fails" -eq 0 ]
