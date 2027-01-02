# Status — smart-home-charts

> MàJ : 2027-01-02

**État :** Library chart `common` en 4.10.1 — addon `externalSecrets` avec **groupes
par consommateur** (`groups.<nom>` → un ExternalSecret `<fullname>-<nom>-secrets`,
auto-câblé sur l'`additionalContainers` homonyme) : borne l'atomicité de synchro ESO
au conteneur concerné (feature née du revert alfred-voice du 2026-07-19). La 4.10.1
corrige la 4.10.0 : séparateurs `---` désormais émis explicitement (le chomping les
collait à la ligne précédente → documents fusionnés par YAML, objet silencieusement
pruné par Helm). Déployé en prod via agent-pod 0.3.1 (alfred).

**Chart `lares` 0.1.0** — l'accueil de la maison, sur `common` 4.10.1 : un exemplaire, `RollingUpdate`, port 8080,
sondes `/sante`, disque en lecture seule. La fusion dans `main` le publie. À poser côté cluster : `liens` (texte, posé
dans `LARES_LIENS`), `env.LARES_ADRESSE`, `env.LARES_OIDC_EMETTEUR`, `image.tag`, `imagePullSecrets`,
`ingress.main.hosts` et `tls`, `externalSecrets.store` et `data.LARES_OIDC_SECRET.key`.
Ses assertions (`tests/lares-chart.test.sh`, `tests/lares-chart-critere.test.sh`) sont hors de la suite : à la main.
⚠️ `liens` passe par `tpl` et un aller-retour YAML : la suite `<no value>` est effacée, U+0085 devient une espace,
et U+2028 ou U+2029 dans un texte de plusieurs lignes peuvent faire échouer le rendu (`YAML parse error`). Son format : `tests/valeurs/lares.yaml` (le service ne contrôle que `nom` et `contact` ;
les règles d'une entrée : `docs/systemes/socle.md`, « Données », d'`AntorFr/lares`, branche `epic/accueil`) ; vide, le chart se rend et le service refuse de démarrer.
Rendu : `helm dependency update charts/lares`, puis `helm template t charts/lares -f tests/valeurs/lares.yaml`.
`tests/lares-chart.test.sh` exige la dernière version publiée de `common`.

**Chart `transcript` 0.2.0** — la page et l'API de transcript (port 8080, Ingress) et son MCP
(port `mcp`, `service.main.ports.mcp.port`, 8081 ; `TRANSCRIPT_PORT_MCP` en dérive) au conteneur et au
Service. Par défaut l'Ingress ne vise que `http` ; aucune garde ne l'impose : les valeurs du cluster ne
doivent pas router vers `mcp`. Le Service est `ClusterIP`, sans `NetworkPolicy` : tout pod du cluster l'atteint ; le port `mcp` ne s'ouvre
qu'avec un jeton d'API, `http` avec un jeton ou une session (`/healthz` sans rien). De l'extérieur, la page
et l'API passent par l'Ingress, le MCP seul par Tessera Guard (`k8s-home-lab`). `0.2.0` est la version qu'épingle `k8s-home-lab` ; la fusion dans `main`
la publie.
Rendu : `helm dependency update charts/transcript`, puis `helm template t charts/transcript -f
tests/valeurs/transcript.yaml` (les valeurs à poser sont commentées dans `values.yaml`). Ses assertions
(`tests/transcript-chart.test.sh`) ne sont pas jouées par la suite : les lancer à la main.

**Suite de tests (2026-11-15)** — déclarée dans `.sdlc.yaml` (`tests:`), jouée par
`scripts/suite-attestee.sh` : `helm lint` + `helm template` de chaque chart de `charts/*/` (lint
seul pour `common`, library), rapport TAP `resultats.tap`, ~6 min (délai 20m). Aucun
cluster requis. `lint-test.yaml` est supprimé : plus aucun workflow ne joue la suite ; `ct install`
et le contrôle d'incrément de version ne sont plus joués nulle part. Piège : un chart qui exige des
valeurs pour se rendre (`engarde`, `kurrier`) les trouve dans `tests/valeurs/<chart>.yaml`.

**Chart `kanevas` 0.1.0 (2026-10-02, PR ouverte)** — socle de Kanevas : passe-plat vers `common`
4.10.1, sondes sur `GET /healthz` port 3000, ingress et persistance désactivés par défaut, activés
par `k8s-home-lab` avec le tag d'image. À fusionner avant `k8s-home-lab` : sa fusion déploie.

**Chart `adestia` 0.1.0 (05/09)** — remplace `agent-pod` pour les trois corps
(alfred, skippy, nestor). `agent-pod` portait encore le nom et la description de
l'architecture débranchée le 05/09 (agent-gw + claude-pod) et pointait vers le repo
`agent-pods`, alors que l'image déployée est `ghcr.io/antorfr/adestia`. Le chart est
un passe-plat vers `common` 4.10.1 : mêmes templates, values réécrites sur la forme
réelle (port 8730, volumes `workspace`/`home`/`data`, `enableServiceLinks: false`).
⚠️ **Le rendu est identique à un détail près : `app.kubernetes.io/name` passe de
`agent-pod` à `adestia`, et ce label est dans le `selector` — immuable.** Vérifié par
parsing des deux rendus avec les vraies values de skippy : 5 objets, mêmes kinds et
mêmes noms (`fullnameOverride` protège tout le reste), seul le selector diffère. La
bascule impose donc de **supprimer les 3 Deployments** pour qu'ils soient recréés ;
aucune donnée en jeu (hostPath, et le seul PVC — `alfred-memoire-perso`, NFS — est en
`existingClaim`, hors périmètre du chart).

**Prochaines étapes :**
- [ ] Migrer les charts en retard vers common 4.10.0 quand on les touche (règle n°1)
- [ ] `agent-pod` : plus aucun consommateur après la bascule — le déprécier ou le
      supprimer du repo (les versions déjà publiées restent dans l'index)
