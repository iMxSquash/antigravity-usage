# Fiche projet (pipeline ship)

Lue par chaque thread du pipeline. Elle garde ce que le code ne dit pas tout seul. Les commandes sont dans `config.json`.

## Stack
App macOS 26+ de barre de menus. Swift 6.2 (concurrence stricte), SwiftPM sans dépendance tierce, SwiftUI avec un peu d'AppKit, Swift Testing. Build avec Xcode 27.

## Architecture
- `Sources/QuotaKit/` : bibliothèque sans UI (trouver et lancer la CLI, décoder son JSON, règles pures). `Sources/AntigravityUsage/` : l'app SwiftUI, qui importe QuotaKit, jamais l'inverse.
- Seul QuotaKit est testé : toute logique qui mérite un test va dans QuotaKit, sous forme de fonction pure.
- `QuotaStore` possède l'état du quota et le cycle de rafraîchissement (`poll`, `refreshIfStale`, `refresh`). `AppSettings` possède toutes les préférences.

## Maisons du code partagé (source unique)
- Calculs sur les quotas : `Sources/QuotaKit/QuotaModels.swift`
- Libellés, niveaux et dates affichés : `Sources/AntigravityUsage/QuotaFormatting.swift` (`QuotaLevel`, `ResetFormatting`, `AppLocale.current` pour toute date ou nombre)
- Composants UI : un fichier par composant dans `Sources/AntigravityUsage/` (`WarningLabel`, `QuotaRing`, `AntigravityMark`) ; réglages dans `Settings/` (`settingsForm()` dans `SettingsView.swift`)
- `MenuRow`, `QuotaBar` et `ErrorBanner` sont privés dans `QuotaPanelView.swift` : à extraire dans leur fichier s'ils servent ailleurs
- Couleurs : `Sources/AntigravityUsage/Theme.swift`. Typo : styles système. Espacements : `private static let` de chaque vue
- Préférences : `AppSettings.swift` (enum `Key`). Délais et URLs : `private static let` du type qui s'en sert, unité dans le nom
- Textes : `Localization/Localizable.xcstrings`, en anglais et en français

## Conventions
- `@Observable` et `@MainActor` pour l'état ; dépendances internes en `@ObservationIgnored`, état exposé en `private(set)`. Travail bloquant hors du main actor (`CLIRunner`).
- Erreurs : enums typés dans QuotaKit, traduits en texte localisé par `QuotaStore.describe`.
- Logs : `Logger` avec le sous-système `dev.elwen.antigravity-usage`.
- Commentaires en anglais, sur le pourquoi. Commits et PR en Conventional Commits, merge en squash.
- Un changement visible met à jour `CHANGELOG.md` et `README.md`.

## Tests
- Swift Testing dans `Tests/QuotaKitTests/`, fixtures JSON dans `Fixtures/`. Chaque correction de bug a son test de régression.
- La CLI est remplacée par un script shell temporaire (`FakeCLI` dans `CLIRunnerTests.swift`), le HOME par un dossier temporaire (`FakeHome` dans `CLILocatorTests.swift`). Les dates se passent en paramètre.
- `scripts/test-coverage.sh` lance les tests et écrit le rapport lcov. Il ne contient que QuotaKit : le gate ne mesure pas la couverture de l'app, donc une vérification visuelle reste nécessaire.
- Pas de web : ni Playwright, ni serveur de dev, ni `preview_*`. L'UI se vérifie à la main en mode démo : `./scripts/bundle.sh`, puis `open "build/Antigravity Usage.app" --args -DemoMode YES -AppleLanguages "(fr)"` (quitter d'abord l'instance ouverte).

## Pièges
- Jamais la vraie CLI dans un test, ni un vrai compte dans une capture : l'auto-start dépense du quota, et les captures se font en mode démo.
- Auto-start : ne pas assouplir `SessionAutoStart.shouldStart`, ni retirer la relecture du quota juste avant l'envoi.
- Veille : le polling s'arrête pendant la veille, car la CLI ouvre une page de connexion quand son jeton ne se renouvelle pas.
- La CLI est lancée sans le `PATH` du shell. Un chemin personnalisé est le seul essayé.
- `swift run` ne montre que l'anglais et n'a pas d'identifiant de bundle : utiliser le bundle.
- Nouvelle chaîne : suivre la section « Languages » du README (build propre, sinon `xcstringstool sync` marque les autres clés comme périmées).
- L'identifiant `dev.elwen.antigravity-usage` porte les préférences et les logs des utilisateurs : ne pas le changer.
- L'updater compare `CFBundleShortVersionString` au tag de la release et attend un zip produit par `bundle.sh`.
