#!/usr/bin/env bash
# Tests du chart temps-ecran : rendu avec les valeurs d'exemple et cas limites (helm seul).
# Usage : tests/temps-ecran-chart.test.sh   (sort non nul au premier échec)
set -u
RACINE=$(cd "$(dirname "$0")/.." && pwd)
CH="$RACINE/charts/temps-ecran"
VAL="$RACINE/tests/valeurs/temps-ecran.yaml"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
fails=0
verifie() { local nom=$1; shift; if "$@"; then echo "ok - $nom"; else echo "not ok - $nom"; fails=$((fails+1)); fi; }
egal() { [ "$1" = "$2" ] || { echo "  attendu « $2 », obtenu « $1 »" >&2; return 1; }; }
helm repo add smart-home-charts https://antorfr.github.io/smart-home-charts >/dev/null 2>&1
cp -r "$CH" "$TMP/temps-ecran"; CH="$TMP/temps-ecran"
helm dependency build "$CH" >/dev/null 2>&1 || { echo "dépendance common injoignable"; exit 2; }
R="$TMP/rendu.yaml"
helm template t "$CH" -f "$VAL" >"$R" 2>"$TMP/err"; verifie "rendu exemple" test $? -eq 0
# objet <Kind> <rendu> : le document de ce kind seul
objet() { awk -v k="kind: $1" '/^---/{if(on)printf "%s",d; d="";on=0;next} {d=d $0 "\n"} $0==k{on=1} END{if(on)printf "%s",d}' "$2"; }
# bloc <clé> : la clé indentée de 6 espaces (spec du pod) et ce qu'elle contient
bloc() { objet Deployment "$2" | awk -v k="      $1:" '$0==k{on=1;print;next} on&&/^      [A-Za-z]/{on=0} on'; }
D="$TMP/deploiement.yaml"; objet Deployment "$R" >"$D"
bloc containers "$R" >"$TMP/service.yaml"
bloc initContainers "$R" >"$TMP/droits.yaml"
S="$TMP/service.yaml"; I="$TMP/droits.yaml"

verifie "un exemplaire" grep -qx '  replicas: 1' "$D"
verifie "Recreate" grep -qx '    type: Recreate' "$D"
for sonde in livenessProbe readinessProbe startupProbe; do
  verifie "$sonde : /healthz 8090" egal "$(grep -A4 "$sonde:" "$S" | awk '$1=="path:"||$1=="port:"{printf "%s ",$2}')" '/healthz 8090 '
done
verifie "port du conteneur 8090" grep -q 'containerPort: 8090' "$S"
verifie "service en 65532" grep -q 'runAsUser: 65532' "$S"
verifie "groupe 65532" grep -q 'runAsGroup: 65532' "$S"
verifie "service non root" grep -q 'runAsNonRoot: true' "$S"
verifie "disque en lecture seule" grep -q 'readOnlyRootFilesystem: true' "$S"
verifie "sans élévation" grep -q 'allowPrivilegeEscalation: false' "$S"
verifie "pas privilégié" bash -c "! grep -q 'privileged: true' '$D'"
verifie "droits : busybox 1.37.0" grep -q 'image: busybox:1.37.0' "$I"
verifie "droits : nommé" grep -q 'name: droits' "$I"
verifie "droits : root" grep -q 'runAsUser: 0' "$I"
verifie "un seul conteneur en root" egal "$(grep -c 'runAsUser: 0$' "$D")" 1
verifie "droits : donne /data à 65532" bash -c "tr -d ' \n' <'$I' | grep -q -- '-chown-\"\?-R\"\?-65532:65532-/data'"
# monte <fichier> : le volume monté sur /data, quel que soit l'ordre des clés
monte() { awk '$1=="volumeMounts:"{on=1;next} on&&$1=="-"{n="";m=""} on{k=($1=="-")?$2:$1; v=($1=="-")?$3:$2; if(k=="name:")n=v; if(k=="mountPath:")m=v; if(n!=""&&m=="/data"){print n;exit}}' "$1"; }
verifie "service : volume data sur /data" egal "$(monte "$S")" data
verifie "droits : même volume sur /data" egal "$(monte "$I")" data
bloc volumes "$R" >"$TMP/volumes.yaml"
verifie "volume data en hostPath DirectoryOrCreate" egal "$(tr -d ' \n' <"$TMP/volumes.yaml")" 'volumes:-name:datahostPath:path:/mnt/data/temps-ecran/datatype:DirectoryOrCreate'
verifie "enableServiceLinks false" grep -q 'enableServiceLinks: false' "$D"
verifie "pas de jeton de compte de service" grep -q 'automountServiceAccountToken: false' "$D"
# variable <nom> : la valeur de la variable dans le conteneur du service
variable() { awk -v n="$1" 'v{print $2;v=0} $1=="-"&&$2=="name:"&&$3==n{v=1}' "$S" | tr -d '"'; }
verifie "TEMPS_ECRAN_DONNEES" egal "$(variable TEMPS_ECRAN_DONNEES)" /data
verifie "TEMPS_ECRAN_OIDC_CLIENT" egal "$(variable TEMPS_ECRAN_OIDC_CLIENT)" temps-ecran
verifie "TEMPS_ECRAN_ADRESSE" egal "$(variable TEMPS_ECRAN_ADRESSE)" https://temps-ecran.example.test
verifie "TEMPS_ECRAN_ACCUEIL" egal "$(variable TEMPS_ECRAN_ACCUEIL)" https://me.example.test
verifie "TEMPS_ECRAN_OIDC_EMETTEUR" egal "$(variable TEMPS_ECRAN_OIDC_EMETTEUR)" https://auth.example.test
verifie "aucun TEMPS_ECRAN_BOUCHON" bash -c "! grep -q TEMPS_ECRAN_BOUCHON '$R'"
verifie "Ingress vers 8090" egal "$(objet Ingress "$R" | awk 'v{print $2;v=0} $1=="port:"{v=1}' | tr '\n' ' ')" '8090 '
objet ExternalSecret "$R" >"$TMP/es.yaml"
verifie "ExternalSecret sert le secret OIDC" grep -q 'secretKey: TEMPS_ECRAN_OIDC_SECRET' "$TMP/es.yaml"
verifie "magasin en valeur" grep -q 'name: openbao-exemple' "$TMP/es.yaml"
verifie "chemin en valeur" grep -q 'key: oidc/temps-ecran' "$TMP/es.yaml"
verifie "secret injecté par envFrom" bash -c "grep -A3 'envFrom:' '$S' | grep -q 'name: t-temps-ecran-secrets'"
verifie "pas de secret en clair" bash -c "! grep -q 'name: TEMPS_ECRAN_OIDC_SECRET' '$R' && ! grep -q '^kind: Secret' '$R'"
verifie "imagePullSecrets ghcr-pull" bash -c "grep -A1 imagePullSecrets '$D' | grep -q 'name: ghcr-pull'"
verifie "dépendance common = dernière publiée" bash -c "helm search repo smart-home-charts/common -o json | grep -q '\"version\":\"'\$(grep -A3 'name: common' '$CH/Chart.yaml' | sed -n 's/.*version: //p')'\"'"
verifie "version du chart 0.1.0" grep -qx 'version: 0.1.0' "$CH/Chart.yaml"
# volume éteint (défaut) : ni volume, ni montage, ni conteneur d'initialisation
helm template t "$CH" -f "$VAL" --set persistence.data.enabled=false >"$TMP/nu.yaml" 2>&1; verifie "rendu sans volume" test $? -eq 0
verifie "sans volume : rien sur /data à monter" bash -c "! grep -Eq 'initContainers|mountPath|hostPath' '$TMP/nu.yaml'"
verifie "volume éteint par défaut" bash -c "grep -A2 '^  data:' '$CH/values.yaml' | grep -q 'enabled: false'"
helm template t "$CH" -f "$VAL" --set persistence.data.hostPath=/srv/autre >"$TMP/chemin.yaml" 2>&1
verifie "chemin du volume en valeur" grep -q 'path: /srv/autre' "$TMP/chemin.yaml"
verifie "aucun domaine dans values.yaml" bash -c "! grep -v '^ *#' '$CH/values.yaml' | grep -v ghcr.io | grep -Eq '[a-z0-9-]+\.(fr|com|net|org|io|lan|local)\b'"
verifie "défauts sans magasin : échec explicite" bash -c "! helm template t '$CH' >/dev/null 2>&1"
# --- revue : le rendu relu comme objets (YAML -> JSON par helm, puis jq), et les valeurs de l'Ingress
mkdir -p "$TMP/json/templates"
printf 'apiVersion: v2\nname: json\nversion: 0.0.1\n' >"$TMP/json/Chart.yaml"
printf '{{ range regexSplit "(?m)^---.*$" .Values.doc -1 }}{{ with fromYaml . }}\n---\n{{ toJson . }}\n{{ end }}{{ end }}\n' >"$TMP/json/templates/j.yaml"
# json <rendu> : un objet JSON par document
json() { helm template j "$TMP/json" --set-file doc="$1" | grep '^{'; }
json "$R" >"$TMP/objets.json"
# vrai <filtre jq> : sur le tableau des objets rendus ($d Deployment, $s Service, $i Ingress, $e ExternalSecret)
vrai() { jq -se '(map(select(.kind=="Deployment"))[0]) as $d | (map(select(.kind=="Service"))[0]) as $s
  | (map(select(.kind=="Ingress"))[0]) as $i | (map(select(.kind=="ExternalSecret"))[0]) as $e
  | $d.spec.template.spec as $p | '"$1" "$TMP/objets.json" >/dev/null; }
verifie "le service et droits montent le même volume déclaré sur /data" vrai \
  '[($p.containers + $p.initContainers)[].volumeMounts[] | select(.mountPath=="/data" and (.readOnly|not)) | .name] == ["data","data"] and ([$p.volumes[].name] | index("data") != null)'
verifie "droits est le seul à pouvoir être root" vrai \
  '[($p.containers + ($p.initContainers // []))[] | select(.securityContext.runAsUser == 0 or .securityContext.runAsNonRoot != true) | .name] == ["droits"]'
verifie "le Service vise le port 8090 du conteneur" vrai \
  '($s.spec.ports[0]) as $sp | $sp.port == 8090 and ([$p.containers[0].ports[] | select(.name == $sp.targetPort) | .containerPort] == [8090])'
verifie "l'Ingress mène à ce Service" vrai \
  '[$i.spec.rules[].http.paths[].backend.service | [.name, .port.number]] == [[$s.metadata.name, 8090]]'
verifie "hôte et TLS de l'Ingress pris des valeurs" vrai \
  '[$i.spec.rules[].host] == ["temps-ecran.example.test"] and $i.spec.tls == [{"hosts":["temps-ecran.example.test"],"secretName":"temps-ecran-tls"}]'
verifie "le Secret de l'ExternalSecret est celui que lit le service" vrai \
  '[$p.containers[0].envFrom[].secretRef.name] == [$e.spec.target.name] and ($e.spec.data == [{"secretKey":"TEMPS_ECRAN_OIDC_SECRET","remoteRef":{"key":"oidc/temps-ecran","property":"client_secret"}}])'
# sans hôte ni TLS donnés : aucun domaine ne sort des valeurs par défaut
helm template t "$CH" --set externalSecrets.store=s --set externalSecrets.data.TEMPS_ECRAN_OIDC_SECRET.key=k >"$TMP/defaut.yaml" 2>&1; verifie "rendu par défaut, coffre seul donné" test $? -eq 0
json "$TMP/defaut.yaml" >"$TMP/objets.json"
verifie "par défaut : ni hôte, ni TLS, ni adresse" vrai \
  '([$i.spec.rules[]?.host, $i.spec.tls[]?.hosts[]?] | map(select(. != null and . != "")) == []) and ([$p.containers[0].env[] | select(.name | test("ADRESSE|ACCUEIL|EMETTEUR")) | .value // ""] == ["","",""])'
[ "$fails" -eq 0 ]
