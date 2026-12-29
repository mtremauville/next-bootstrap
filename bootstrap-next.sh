#!/usr/bin/env bash
# bootstrap-next.sh
# Prépare Next : dossiers locaux, repos GitHub, Project avec les 36 user stories,
# protection de main, CI et CD. Peut être relancé sans tout casser.
set -euo pipefail

OWNER="mtremauville"
ROOT="$HOME/code/next"
API="next-api"
WEB="next-web"
PROJET="Next"

# ---------------------------------------------------------------- 1. Vérifications
echo "1/7  Vérifications"
for outil in git gh; do
  command -v "$outil" >/dev/null || { echo "Il manque l'outil : $outil"; exit 1; }
done
git config user.email >/dev/null || { echo "Réglage manquant : git config --global user.email \"toi@exemple.fr\""; exit 1; }
gh auth status >/dev/null 2>&1 || { echo "Connecte-toi d'abord : gh auth login"; exit 1; }
if ! gh auth status 2>&1 | grep -q "'project'"; then
  echo "GitHub va te demander la permission de gérer les Projects."
  gh auth refresh -s project
fi

# ---------------------------------------------------------------- 2. Dossiers et repos
creer_repo() {
  local nom="$1" description="$2"
  mkdir -p "$ROOT/$nom/.github"
  cd "$ROOT/$nom"
  if [ ! -d .git ]; then
    git init -q -b main
    printf '# %s\n\n%s\n' "$nom" "$description" > README.md
    printf '.DS_Store\n.env\n.env.*\n!.env.example\nnode_modules/\n' > .gitignore
    cat > .github/pull_request_template.md <<'EOF'
## Contexte
Pourquoi cette PR ? User story liée : Closes mtremauville/next-api#

## Changements
-

## Tests
- [ ] Les tests ont été écrits avant le code (rouge, vert, refactor)
- [ ] Tous les tests passent

## Captures
Pour le front : avant et après, sur ordinateur, tablette et smartphone.

## Checklist
- [ ] Les contrôles automatiques passent
- [ ] Aucun secret dans le code
- [ ] La documentation est à jour
EOF
    git add .
    git commit -q -m "chore(setup): initialize repository"
  fi
  if ! gh repo view "$OWNER/$nom" >/dev/null 2>&1; then
    gh repo create "$OWNER/$nom" --public --description "$description" --source=. --remote=origin --push
  fi
  git show-ref --verify --quiet refs/heads/dev || git branch dev
  git push -q -u origin dev
  gh repo edit "$OWNER/$nom" --default-branch dev --delete-branch-on-merge \
    --enable-squash-merge --enable-merge-commit=false --enable-rebase-merge=false
  echo "     $nom prêt"
}

echo "2/7  Dossiers locaux et repos GitHub"
mkdir -p "$ROOT"
creer_repo "$API" "API Rails de Next : recommandations, planning des sorties et suivi des séries et films"
creer_repo "$WEB" "Front React de Next : swipe, frise des sorties et fiches de suivi"

# ---------------------------------------------------------------- 3. CI et CD (fichiers)
# Les fichiers sont écrits mais pas commités : ils partent dans la PR 1 (API) et la PR 2 (front),
# en même temps que le code qu'ils vérifient.
ecrire_ci_api() {
  local dossier="$ROOT/$API/.github/workflows"
  mkdir -p "$dossier"
  [ -f "$dossier/ci.yml" ] || cat > "$dossier/ci.yml" <<'EOF'
name: CI

on:
  pull_request:
  push:
    branches: [main, dev]

jobs:
  lint:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: ruby/setup-ruby@v1
        with:
          ruby-version: .ruby-version
          bundler-cache: true
      - run: bin/rubocop -f github

  security:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: ruby/setup-ruby@v1
        with:
          ruby-version: .ruby-version
          bundler-cache: true
      - run: bin/brakeman --no-pager

  test:
    runs-on: ubuntu-latest
    services:
      postgres:
        image: postgres:16
        env:
          POSTGRES_USER: postgres
          POSTGRES_PASSWORD: postgres
        ports:
          - 5432:5432
        options: >-
          --health-cmd "pg_isready -U postgres"
          --health-interval 10s
          --health-timeout 5s
          --health-retries 5
    env:
      RAILS_ENV: test
      DATABASE_URL: postgres://postgres:postgres@localhost:5432/next_api_test
    steps:
      - uses: actions/checkout@v4
      - uses: ruby/setup-ruby@v1
        with:
          ruby-version: .ruby-version
          bundler-cache: true
      - run: bin/rails db:prepare
      - run: bundle exec rspec
EOF
  # CD de l'API : lancé à la main tant que Kamal n'est pas configuré (PR 3).
  # En PR 3, remplace "workflow_dispatch:" par "push: { branches: [main] }".
  [ -f "$dossier/deploy.yml" ] || cat > "$dossier/deploy.yml" <<'EOF'
name: Deploy

on:
  workflow_dispatch:

concurrency:
  group: deploy
  cancel-in-progress: false

jobs:
  deploy:
    runs-on: ubuntu-latest
    env:
      KAMAL_REGISTRY_PASSWORD: ${{ secrets.KAMAL_REGISTRY_PASSWORD }}
      RAILS_MASTER_KEY: ${{ secrets.RAILS_MASTER_KEY }}
    steps:
      - uses: actions/checkout@v4
      - uses: ruby/setup-ruby@v1
        with:
          ruby-version: .ruby-version
          bundler-cache: true
      - uses: webfactory/ssh-agent@v0.9.0
        with:
          ssh-private-key: ${{ secrets.SSH_PRIVATE_KEY }}
      - uses: docker/setup-buildx-action@v3
      - run: printf '%s' "$RAILS_MASTER_KEY" > config/master.key
      - run: bundle exec kamal deploy
EOF
}

ecrire_ci_web() {
  local dossier="$ROOT/$WEB/.github/workflows"
  mkdir -p "$dossier"
  [ -f "$dossier/ci.yml" ] || cat > "$dossier/ci.yml" <<'EOF'
name: CI

on:
  pull_request:
  push:
    branches: [main, dev]

jobs:
  front:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v4
      - uses: actions/setup-node@v4
        with:
          node-version: 22
          cache: npm
      - run: npm ci
      - run: npm run lint
      - run: npx vitest run --passWithNoTests
      - run: npm run build
EOF
}

echo "3/7  CI et CD : fichiers écrits dans .github/workflows"
ecrire_ci_api
ecrire_ci_web

# ---------------------------------------------------------------- 4. Étiquettes
creer_etiquettes() {
  local repo="$OWNER/$API"
  gh label create "priorite:must"   --repo "$repo" --color D93F0B --description "Indispensable" --force
  gh label create "priorite:should" --repo "$repo" --color FBCA04 --description "Ensuite" --force
  gh label create "priorite:could"  --repo "$repo" --color 0E8A16 --description "Bonus" --force
  gh label create "epic:landing"         --repo "$repo" --color FFB000 --description "Epic 1 : Landing page" --force
  gh label create "epic:compte"          --repo "$repo" --color FF7A1A --description "Epic 2 : Compte et connexion" --force
  gh label create "epic:onboarding"      --repo "$repo" --color FF5A5F --description "Epic 3 : Onboarding" --force
  gh label create "epic:swipe"           --repo "$repo" --color 3DDC97 --description "Epic 4 : Swipe" --force
  gh label create "epic:recommandations" --repo "$repo" --color 4CC9F0 --description "Epic 5 : Recommandations" --force
  gh label create "epic:planning"        --repo "$repo" --color 1D76DB --description "Epic 6 : Planning des sorties" --force
  gh label create "epic:suivi"           --repo "$repo" --color 0E8A16 --description "Epic 7 : Suivi" --force
  gh label create "epic:pwa"             --repo "$repo" --color 006B75 --description "Epic 8 : PWA et responsive" --force
  gh label create "epic:admin"           --repo "$repo" --color 6A737D --description "Epic 9 : Administration" --force
  gh label create "epic:fiches"          --repo "$repo" --color B60205 --description "Epic 10 : Fiches et statuts" --force
}
echo "4/7  Étiquettes (priorité et epic)"
creer_etiquettes >/dev/null

# ---------------------------------------------------------------- 5. Project
echo "5/7  GitHub Project « $PROJET »"
PROJET_NUM="$(gh project list --owner "@me" --format json \
  --jq ".projects[] | select(.title==\"$PROJET\") | .number" | head -n 1)"
if [ -z "$PROJET_NUM" ]; then
  PROJET_NUM="$(gh project create --owner "@me" --title "$PROJET" --format json --jq '.number')"
fi
gh project link "$PROJET_NUM" --owner "$OWNER" --repo "$API" >/dev/null
gh project link "$PROJET_NUM" --owner "$OWNER" --repo "$WEB" >/dev/null
echo "     Project numéro $PROJET_NUM"

# ---------------------------------------------------------------- 6. Backlog : 36 user stories
# us ID PRIORITÉ EPIC PR TITRE HISTOIRE
us() {
  local url
  url="$(gh issue create --repo "$OWNER/$API" \
    --title "$1 $5" \
    --body "$6"$'\n\n'"**PR prévue :** $4"$'\n'"**Priorité :** $2" \
    --label "priorite:$2" --label "epic:$3")"
  gh project item-add "$PROJET_NUM" --owner "@me" --url "$url" >/dev/null
  echo "     $1 créée"
  sleep 2
}

echo "6/7  Les 36 user stories deviennent des issues du Project"
if [ -f "$ROOT/.backlog-cree" ]; then
  echo "     déjà fait, on passe"
else
  us US-01 must landing "13" "Landing page animée" "En tant que visiteur, je veux une landing page animée qui explique Next en 10 secondes, afin d’avoir envie de l’essayer."
  us US-02 must landing "13" "Bouton Commencer visible" "En tant que visiteur, je veux un bouton « Commencer » visible à tout moment, afin de swiper sans attendre."
  us US-03 must compte "7" "Dix swipes visiteur" "En tant que visiteur, je peux swiper 10 affiches, puis l’app me propose de me connecter ou de créer un compte, afin de ne pas perdre mes choix."
  us US-04 must compte "4 et 5" "Connexion et inscription en une modale" "En tant que visiteur, je me connecte ou m’inscris dans une seule fenêtre modale, par email et mot de passe."
  us US-05 should compte "5" "Connexion avec Google" "En tant que visiteur, je me connecte avec Google, afin d’aller plus vite."
  us US-06 must compte "4" "Déconnexion et suppression du compte" "En tant qu’utilisateur, je me déconnecte et je supprime mon compte et mes données, après une modale de confirmation."
  us US-07 must onboarding "8" "Choix des genres et des plateformes" "En tant que nouvel utilisateur, je choisis mes genres et mes plateformes de streaming en quelques écrans, afin que les premières recommandations soient pertinentes."
  us US-08 should onboarding "8" "Tutoriel du swipe" "En tant que nouvel utilisateur, je vois un court tutoriel du swipe, que je peux passer."
  us US-09 must swipe "7" "Swipe cœur ou croix" "En tant qu’utilisateur, je vois une affiche de film ou série à la fois et je réponds avec deux boutons : cœur (j’aime) ou croix (je n’aime pas)."
  us US-10 must swipe "7" "Fiche d’un titre avant de choisir" "En tant qu’utilisateur, je peux ouvrir la fiche d’un titre (synopsis, casting, bande-annonce, plateformes) avant de choisir."
  us US-11 should swipe "7" "Annuler le dernier swipe" "En tant qu’utilisateur, je peux annuler mon dernier swipe."
  us US-12 must recommandations "9" "Liste de recommandations" "En tant qu’utilisateur, je reçois une liste de titres recommandés d’après mes swipes et mes genres."
  us US-13 should recommandations "9" "Explication de la recommandation" "En tant qu’utilisateur, je vois pourquoi un titre m’est recommandé (une phrase générée par l’IA)."
  us US-14 could recommandations "9" "Filtres des recommandations" "En tant qu’utilisateur, je filtre mes recommandations par plateforme, durée ou année."
  us US-15 must planning "10" "Frise des prochaines sorties" "En tant qu’utilisateur, je parcours une frise horizontale des prochaines sorties de films et de séries."
  us US-16 must planning "10" "Choix d’une date ou d’une plage" "En tant qu’utilisateur, je choisis une date ou une plage de dates et je vois ce qui sort."
  us US-17 should planning "10" "Sorties selon mes goûts" "En tant qu’utilisateur, je vois en premier les sorties qui correspondent à mes goûts."
  us US-18 should planning "10 et 12" "Suivre une sortie et recevoir un rappel" "En tant qu’utilisateur, je suis un titre et je reçois un rappel le jour de sa sortie."
  us US-19 must suivi "11" "Ajouter un titre à ma liste" "En tant qu’utilisateur, j’ajoute un titre à ma liste (film : à voir ou vu ; série : à voir, en cours ou terminée), avec une notification de confirmation."
  us US-20 must suivi "11" "Cocher les épisodes vus" "En tant qu’utilisateur, je coche chaque épisode vu d’une série, saison par saison."
  us US-21 should suivi "11" "Retirer un titre de ma liste" "En tant qu’utilisateur, je retire un titre de ma liste, après une modale de confirmation."
  us US-22 could suivi "11" "Mes statistiques" "En tant qu’utilisateur, je vois mes statistiques (heures vues, genres favoris)."
  us US-23 must pwa "2" "Responsive sur tous les écrans" "En tant qu’utilisateur, j’utilise Next sur ordinateur, tablette et smartphone, en portrait et en paysage."
  us US-24 must pwa "12" "Installer Next comme une application" "En tant qu’utilisateur, j’installe Next sur mon écran d’accueil comme une application."
  us US-25 should pwa "12" "Ma liste hors connexion" "En tant qu’utilisateur, je consulte ma liste hors connexion."
  us US-26 should admin "14" "Connexion admin séparée" "En tant qu’admin, je me connecte sur un sous-domaine dédié, avec un compte séparé des utilisateurs."
  us US-27 should admin "14" "Tableau de bord admin" "En tant qu’admin, je consulte un tableau de bord : inscriptions, swipes par jour, titres les plus likés, erreurs de jobs."
  us US-28 must fiches "11" "Fiche film" "En tant qu’utilisateur, j’ouvre la fiche d’un film : affiche, synopsis, durée, distribution, sortie en salles et plateformes."
  us US-29 must fiches "11" "Fiche série" "En tant qu’utilisateur, j’ouvre la fiche d’une série : ses saisons avec leur statut et leur progression, et le prochain épisode à voir."
  us US-30 must fiches "11" "Fiche saison" "En tant qu’utilisateur, j’ouvre la fiche d’une saison : la liste de ses épisodes, chacun avec une case à cocher."
  us US-31 must fiches "11" "Fiche épisode" "En tant qu’utilisateur, j’ouvre la fiche d’un épisode : image, résumé, épisode précédent et suivant."
  us US-32 must fiches "11" "Statut d’un film" "En tant qu’utilisateur, je change le statut d’un film : à voir ou vu."
  us US-33 must fiches "11" "Statut d’une série, d’une saison, d’un épisode" "En tant qu’utilisateur, je change le statut d’une série ou d’une saison (à voir, en cours, terminée) et d’un épisode (à voir ou vu), avec une modale de confirmation quand le changement touche plusieurs épisodes."
  us US-34 must fiches "11" "Saison terminée automatiquement" "En tant qu’utilisateur, je vois une saison passer en terminée quand tous ses épisodes sont vus, en à voir quand aucun ne l’est, et en cours sinon."
  us US-35 must fiches "11" "Série terminée automatiquement" "En tant qu’utilisateur, je vois une série passer en terminée quand toutes ses saisons le sont."
  us US-36 must fiches "10" "Sorties au cinéma dans le planning" "En tant qu’utilisateur, je vois dans le planning des sorties les films qui sortent au cinéma, avec un badge « Au cinéma » et un filtre Tout, Cinéma, Streaming."
  touch "$ROOT/.backlog-cree"
fi

# ---------------------------------------------------------------- 7. Protection de main
# Fait en dernier : une fois main protégée, plus aucun push direct n'est possible.
proteger_main() {
  local repo="$1"; shift
  local controles="" c
  for c in "$@"; do controles="$controles{\"context\":\"$c\"},"; done
  controles="${controles%,}"
  local existantes
  existantes="$(gh api "repos/$OWNER/$repo/rulesets" --jq '.[].name')"
  if printf '%s\n' "$existantes" | grep -qx "Protéger main"; then
    echo "     $repo : déjà protégée"
    return
  fi
  gh api --method POST "repos/$OWNER/$repo/rulesets" --input - >/dev/null <<JSON
{
  "name": "Protéger main",
  "target": "branch",
  "enforcement": "active",
  "conditions": { "ref_name": { "include": ["refs/heads/main"], "exclude": [] } },
  "rules": [
    { "type": "deletion" },
    { "type": "non_fast_forward" },
    { "type": "required_linear_history" },
    { "type": "pull_request", "parameters": {
        "required_approving_review_count": 0,
        "dismiss_stale_reviews_on_push": false,
        "require_code_owner_review": false,
        "require_last_push_approval": false,
        "required_review_thread_resolution": false,
        "allowed_merge_methods": ["squash"] } },
    { "type": "required_status_checks", "parameters": {
        "strict_required_status_checks_policy": true,
        "required_status_checks": [$controles] } }
  ]
}
JSON
  echo "     $repo : main protégée (contrôles exigés : $*)"
}

echo "7/7  Protection de main"
proteger_main "$API" lint security test
proteger_main "$WEB" front

# ---------------------------------------------------------------- Récapitulatif
echo
echo "Terminé."
echo "  Dossiers : $ROOT/$API et $ROOT/$WEB"
echo "  Repos    : https://github.com/$OWNER/$API et https://github.com/$OWNER/$WEB"
echo "  Project  : gh project view $PROJET_NUM --owner \"@me\" --web"
echo
echo "Suite : PR 1 dans $ROOT/$API (rails new . --force), PR 2 dans $ROOT/$WEB."
echo "Les fichiers .github/workflows partent dans ces PR, avec le code qu'ils vérifient."
