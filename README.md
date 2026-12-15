# Sillage

Sillage est une application SwiftUI privée pour iPhone (iOS 17 ou version ultérieure). Elle affiche les soldes, l’historique, les dépenses par catégorie et les plafonds mensuels. Au premier lancement, le mode démo fonctionne sur l’iPhone avec des opérations fictives et mémorise les modifications.

## Compilation iOS

Le workflow **iPhone** de GitHub Actions génère le projet avec XcodeGen, compile la cible iPhone et exécute les tests XCTest sur un simulateur. L’artefact Sillage-iPhone-non-signe sert à vérifier la compilation. L’installation sur un appareil exige une signature Apple et un profil de distribution pour cet appareil.

Sur un Mac avec Xcode et XcodeGen, lancer `xcodegen generate`, ouvrir `Sillage.xcodeproj`, puis sélectionner l’équipe Apple. Pour une installation privée depuis Windows, la compilation signée peut être exécutée sur GitHub Actions une fois le certificat de distribution et le profil Ad Hoc créés pour l’identifiant d’application de votre équipe et pour l’UDID de votre iPhone. Stocker ces éléments dans des secrets GitHub. Le workflow de vérification fourni ne les utilise pas.

## Serveur privé

Le serveur fonctionne avec Node.js 24 et sans dépendance npm. Les coordonnées bancaires et les sessions restent côté serveur. Les opérations utilisent des centimes d’euro, et les comptes dans d’autres devises sont écartés. Le stockage serveur est chiffré par AES-256-GCM et doit être placé sur un volume persistant. Exécuter un seul processus par fichier de données et conserver une sauvegarde de la clé avec un accès séparé.

1. Copier `.env.example` dans `.env`. Générer deux valeurs distinctes en lançant deux fois `node -e "console.log(require('node:crypto').randomBytes(32).toString('hex'))"`. Renseigner `SILLAGE_TOKEN` et `SILLAGE_DATA_KEY`.
2. Créer une application Sandbox dans le Control Panel Enable Banking. Renseigner `ENABLE_APP_ID`, `ENABLE_PRIVATE_KEY_FILE` et l’origine publique HTTPS `PUBLIC_ORIGIN`. Autoriser exactement `https://<votre-domaine>/bank/callback` dans Enable Banking. La valeur de `ENABLE_COUNTRY` est `FR` par défaut. Choisir le pays des établissements voulus.
3. Démarrer avec `node --env-file=.env server/index.mjs`. Placer le serveur derrière un proxy HTTPS sur la même machine. Le serveur écoute par défaut sur `127.0.0.1:8787`. Si le proxy écrase l’en-tête `X-Real-IP` avec l’adresse client observée, activer `TRUST_PROXY=1`. Éviter la journalisation des URL du rappel bancaire, qui contiennent le code temporaire.
4. Sur l’iPhone, ouvrir **Comptes**, puis **Réglages**. Saisir l’origine publique et le jeton `SILLAGE_TOKEN`. La clé d’accès est placée dans le trousseau iOS. Choisir **Ajouter une banque**, terminer l’autorisation puis revenir dans Sillage.
5. Pour vos vrais comptes, créer une application Enable Banking Production et activer l’accès aux comptes liés depuis le Control Panel. Utiliser une configuration, un fichier chiffré et une clé de stockage distincts du bac à sable. L’écran **Comptes** indique quand une reconnexion est nécessaire.

Le serveur importe les opérations comptabilisées des 90 derniers jours à chaque synchronisation et conserve l’historique déjà importé. La banque détermine la profondeur réellement disponible. L’identifiant d’écriture sert à la déduplication quand il est fourni. Sinon, le serveur utilise les champs de l’écriture et le nombre d’occurrences de champs identiques. Une banque qui modifie ces champs entre deux lectures peut produire un doublon. Les transactions exclues restent dans l’historique.

Pour tester le serveur localement, exécuter `node --test server/*.test.mjs`. Les tests du connecteur utilisent des réponses simulées. La validation de bout en bout avec Enable Banking requiert votre application Sandbox et son domaine de rappel.

- [Activation des comptes personnels Enable Banking](https://enablebanking.com/docs/api/linked-accounts)
- [Référence de l’API Enable Banking](https://enablebanking.com/docs/api/reference/)
- [Distribution Apple sur appareils enregistrés](https://developer.apple.com/documentation/xcode/distributing-your-app-to-registered-devices)
