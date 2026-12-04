# FlowScale (génération d'images améliorée)

[English](README.md) · **Français**

[![CI](../../actions/workflows/ci.yml/badge.svg)](../../actions/workflows/ci.yml)

> Ce dépôt est basé sur [FlowScale](https://github.com/Yourself101BRO/flowscale) (licence MIT),
> créé par les contributeurs de FlowScale. Il conserve tout leur historique et ajoute un
> algorithme de génération d'images retravaillé ainsi qu'une correction de bug. Voir
> [Ce qui change dans cette version](#ce-qui-change-dans-cette-version).
>
> Maintenu par [ForetSereine](https://github.com/ForetSereine).

**Génération d'images et mise à l'échelle libres pour Windows** : une alternative gratuite et open
source à Lossless Scaling, basée sur les compute shaders Direct3D 11. Un **moteur neuronal**
optionnel (ONNX Runtime) permet l'upscaling et l'interpolation d'images par apprentissage
automatique, avec des modèles que vous pouvez entraîner vous-même.

FlowScale capture n'importe quelle fenêtre (ou un écran entier), l'agrandit pour remplir l'écran,
et peut générer des images intermédiaires pour rendre le mouvement plus fluide. C'est la même idée
que Lossless Scaling, avec des fonctions en plus.

---

## Fonctions principales

| Fonction | FlowScale | Détails |
|---|---|---|
| Génération d'images (flux optique, sans IA) | ✅ x2 / x3 / x4 | Recherche par blocs du grossier au fin avec candidats voisins, choix du vecteur par pixel selon la cohérence bidirectionnelle, déformation qui gère les occlusions |
| Interpolation neuronale (entraînable) | ✅ optionnelle | Déposez un modèle ONNX dans `bin/models/`, ou entraînez-en un avec le pipeline PyTorch fourni |
| Filtres de mise à l'échelle | Plus proche voisin, bilinéaire, bilinéaire net, Lanczos-3, FS1 (adaptatif aux contours), netteté RCAS/CAS | Toutes des implémentations originales en compute shaders HLSL |
| **Shaders utilisateur rechargés à chaud** | ✅ | Déposez un compute shader `.hlsl` dans le dossier des shaders et appuyez sur F5, sans redémarrer |
| Profils par jeu | ✅ | Choisis automatiquement d'après le nom de l'exécutable ou le titre de la fenêtre, enregistrés en JSON |
| Affichage de la latence | ✅ | Latence capture→affichage en direct (p50/p95), i/s de la source et i/s générées |
| Limiteur d'i/s et mouvement prédictif | ✅ | Plafonner la cadence d'affichage, ou extrapoler le mouvement au-delà de la dernière image réelle pour réduire la latence |
| HDR | ✅ (basique) | Chemin Float16 quand la capture et l'écran le permettent |
| Toutes marques de cartes graphiques | ✅ | NVIDIA / AMD / Intel : rien n'est réservé à un fabricant, rien n'a besoin d'être activé |

## À propos du DLSS (à lire)

On ne peut ni légalement ni techniquement intégrer le DLSS de NVIDIA dans un programme tiers : son
SDK est propriétaire, distribué sous accord de confidentialité, lié au pilote NVIDIA et à une
intégration jeu par jeu. Aucune application ne « contient le DLSS » en dehors de la voie
officielle.

FlowScale propose des **voies légales vers le même genre de résultat** :

1. **Upscaling spatial de type NIS** : sa référence publique (NVIDIA Image Scaling) est sous licence
   MIT. FlowScale fournit son propre filtre adaptatif aux contours (FS1) et une accentuation RCAS
   dans le même esprit.
2. **Un upscaler neuronal entraînable** : `neural/training/train_upscaler.py` entraîne un réseau
   sur *vos* propres images et l'exporte en ONNX. Le fichier `bin/models/neural_upscale.onnx` est
   pris en compte automatiquement.
3. **Un interpolateur neuronal entraînable** : `neural/training/train_interpolator.py` entraîne un
   réseau d'interpolation de type RIFE, qui s'utilise dans le même moteur à la place du générateur
   par flux optique.

La faible latence est une priorité : latence maximale d'une image, cadencement par swap chain
« waitable », capture GPU sans copie, et un affichage qui *mesure* la latence capture→affichage
pour que vous puissiez la vérifier.

---

## Ce qui change dans cette version

**Le générateur d'images a été réécrit** (`src/framegen/shaders/*.hlsl`, `FrameGen.cpp`) :

| | Avant | Maintenant |
|---|---|---|
| Recherche grossière (1/4 de résolution) | Bloc 3×3 placé au coin de la case | Bloc 4×4 (16 px source) au centre de la case, départage en faveur des vecteurs courts |
| Affinage (1/2 résolution) | Seulement le vecteur grossier de la case | Zéro + vecteur de la case ±rayon + **les 8 vecteurs voisins ±1** : les objets petits ou fins ne sont plus perdus |
| Déformation | Un seul vecteur lu au pixel, alors qu'il correspond à la position dans l'image *courante*, pas à l'instant *t* | Pour chaque pixel, le vecteur des 3×3 cases voisines dont les deux déformations concordent le mieux |
| Repli en cas d'occlusion | L'image courante **non déformée** (les objets sautent en arrière, ce qui donne des saccades) | L'image **déformée** la plus proche dans le temps |

**Bug corrigé :** la grille de mouvement était dimensionnée avant l'application du préréglage de
qualité. Le préréglage *Performance* (pas de grille de 16) lisait donc une grille construite pour un
pas de 8. La grille est maintenant dimensionnée après le préréglage, et réallouée si on en change en
cours de route.

**Mesures.** Sur des séquences de synthèse dont on connaît l'image exacte attendue (panoramique de
caméra, petits, moyens et rapides objets texturés, t = 0,25 et 0,5), voici l'erreur absolue
moyenne (plus c'est bas, mieux c'est) :

| Méthode | Erreur moyenne |
|---|---|
| Simple fondu entre les deux images | 0,0249 |
| Ancien algorithme de FlowScale | 0,0322 |
| **Cette version** | **0,0121** |

Sur un panoramique de caméra, l'erreur passe de 0,068 à 0,006. Pour refaire les mesures :
`python3 tools/sim/framegen_compare.py subpix` (seul numpy est nécessaire).

**Pas encore vérifié :** ces changements n'ont pas encore tourné sur une vraie machine Windows. Le
C++ a été vérifié à la compilation, mais les shaders (compilés au lancement) n'ont été relus qu'à la
main, et les mesures viennent de scènes de synthèse, pas de vrais jeux. Chaque image générée
demande plus de calcul GPU qu'avant. Signalez tout problème dans les Issues.

## Configuration requise

* Windows 10 20H1 (build 19041) ou Windows 11
* Carte graphique Direct3D 11 (feature level 11.0 ou plus), `DriverConcurrentWrites` recommandé
* Pour compiler sur votre PC : Visual Studio 2022 (charge de travail C++ et composant C++/WinRT),
  CMake et vcpkg. Voir [docs/BUILDING.md](docs/BUILDING.md)
* **Aucun outil de compilation nécessaire** : GitHub Actions compile le programme pour vous (voir
  ci-dessous)

## Télécharger

**[Dernière version → `FlowScale-…-win64.exe`](../../releases/latest)** : un seul fichier, sans
installation et sans compte GitHub. Au premier lancement, il crée ses shaders dans un dossier
`shaders\` à côté de lui (ou dans `%LOCALAPPDATA%\FlowScale\shaders` si ce dossier est protégé en
écriture). La même page propose aussi le zip et la version *neuronale*.

## Récupérer l'exécutable (compilé par GitHub)

Le dépôt contient des workflows GitHub Actions qui compilent, testent et empaquettent tout sur les
machines Windows de GitHub (gratuit pour les dépôts publics).

1. **Ouvrez l'onglet Actions** du dépôt. À chaque push, une exécution *CI* lance trois tâches :
   * `Windows x64 (standard)` : l'application, les shaders et les tests mathématiques
   * `Windows x64 (ONNX neural)` : la même chose, plus le moteur neuronal lié à ONNX Runtime
   * `Linux (portable math tests)` : les tests unitaires de cadencement et de flux optique
2. **Téléchargez l'exe** : ouvrez la dernière exécution terminée et descendez jusqu'à
   *Artifacts*. `FlowScale-win64` et `FlowScale-win64-neural` contiennent chacun un zip prêt à
   l'emploi (`FlowScale.exe`, `shaders\` et `models\`). Il faut être connecté à GitHub pour les
   télécharger. Décompressez où vous voulez et lancez.
3. **Publiez une version** quand vous êtes prêt :
   ```bash
   git tag v0.1.0 && git push origin v0.1.0
   ```
   Le workflow *Release* compile les deux variantes et les joint à une Release GitHub.

## Démarrage rapide

1. Lancez `FlowScale.exe` et choisissez une fenêtre dans la liste.
2. Choisissez un facteur et un filtre de mise à l'échelle, un mode de génération d'images, puis
   appuyez sur **Start**.
3. Une fenêtre sans bordure, au premier plan, prend le contrôle de l'écran cible. **Ctrl+Alt+S**
   arrête, **Ctrl+Alt+G** change le mode de génération d'images, **Ctrl+Alt+H** affiche ou masque
   les statistiques.
4. Les profils sont enregistrés par jeu. Les shaders utilisateur se trouvent dans
   `bin/shaders/user/` (F5 les recharge).

> ⚠️ Anti-triche : FlowScale ne s'injecte jamais dans les jeux, il capture l'écran comme le fait OBS.
> Certains anti-triche en ligne peuvent néanmoins signaler la capture d'écran ou les fenêtres plein
> écran au premier plan. Testez d'abord en solo ou hors ligne, comme avec tout outil de capture.

## Documentation (en anglais)

* [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) : pipeline, threads, budget de latence
* [docs/BUILDING.md](docs/BUILDING.md) : compiler depuis les sources, pas à pas
* [docs/NEURAL_ENGINE.md](docs/NEURAL_ENGINE.md) : upscaler et interpolateur neuronaux, entraînement, ONNX
* [docs/SHADERS.md](docs/SHADERS.md) : écrire son propre shader de mise à l'échelle
* [docs/ROADMAP.md](docs/ROADMAP.md) : feuille de route

## Licence

Le code de FlowScale est sous licence MIT (voir [LICENSE](LICENSE)). Les attributions d'algorithmes
tiers (références AMD RCAS/CAS, ONNX Runtime, nlohmann/json) sont listées dans
[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). FlowScale est une implémentation originale : il ne
contient aucun code de Lossless Scaling, de NVIDIA DLSS ni de binaires AMD FidelityFX.
