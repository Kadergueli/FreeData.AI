# Décision GO/NO-GO — benchmark T+1 et log-ratio — 7 décembre 2026

## Portée et sécurité

Deux workflows GitHub Actions ont terminé avec succès. Les deux expériences sont strictement en lecture seule : aucune écriture Supabase, aucune modification du registre ML, aucun changement de modèle en production, aucune migration, aucun déploiement.

- Benchmark horizons : run `47803196847`, artefact `forecast-horizon-benchmark`.
- Replay T+1 et log-ratio : run `47803050363`, artefact `forecast-t1-logratio-benchmark`.
- Dernière observation réellement disponible : octobre 2026. Les données ont été lues en décembre, mais la date de collecte n'est pas assimilée à une nouvelle observation de prix.
- Unités disposant d'un historique suffisant pour l'étude : XAF/kg et XAF/l. XAF/ea et XAF/head restent sous le seuil minimal d'historique.

## 1. Replay du modèle T+1 actuellement déployé

Le code de production `run_forecasting_pipeline` a été rejoué sans modification, origine par origine. Comparaison sur les mêmes 9 377 observations, 8 origines, séries XAF/kg à variante source unique, sans observations marquées OUTLIER, et avec un vrai relevé 12 mois auparavant pour le comparateur saisonnier.

| Méthode | sMAPE | MAE (XAF/kg) |
|---|---:|---:|
| Modèle hybride T+1 déployé | 12,201 % | 96,752 |
| Moyenne mobile 3 mois | 12,094 % | 97,681 |
| Dernier prix observé | 13,493 % | 102,873 |
| Naïf saisonnier (vrai relevé à 12 mois) | 24,973 % | 201,333 |

Le modèle déployé est très proche de MA3 : MA3 a une sMAPE meilleure de 0,107 point, tandis que le modèle déployé a une MAE légèrement meilleure. Le modèle déployé reste meilleur que le naïf dernier prix et le naïf saisonnier dans ce sous-échantillon. Cette différence ne justifie ni remplacement ni promotion d'un nouveau modèle. Décision : conserver le T+1 actuel et son horizon actuel.

Limite : le loader T+1 de production ne couvre actuellement que XAF/kg ; ce résultat ne peut pas être extrapolé à XAF/l, XAF/ea ou XAF/head.

## 2. Essais log-ratio multi-horizons

Les modèles Ridge et HistGradientBoosting ont été entraînés sur la cible `log(prix_cible / prix_à_origine)`. Ils sont expérimentaux et n'ont jamais remplacé le modèle de production.

Les résultats ci-dessous sont calculés sans OUTLIER, sur toutes les lignes admissibles pour chaque horizon. Chaque comparaison MA3/ML utilise les mêmes lignes de test.

### XAF/kg

| Horizon | Origines | N | MA3 | Meilleur log-ratio ML |
|---:|---:|---:|---:|---:|
| 1 | 8 | 9 554 | 13,096 % | 17,149 % (HGB) |
| 2 | 7 | 8 203 | 13,735 % | 18,297 % (HGB) |
| 3 | 6 | 6 776 | 14,136 % | 18,906 % (HGB) |
| 4 | 5 | 5 306 | 14,445 % | 21,148 % (Ridge) |
| 5 | 4 | 4 107 | 16,039 % | 22,722 % (Ridge) |
| 6 | 3 | 2 913 | 17,123 % | 28,707 % (Ridge) |
| 7 | 2 | 1 698 | 16,136 % | 33,658 % (HGB) |
| 8 | 1 | 744 | 17,531 % | 43,295 % (HGB) |

### XAF/l

| Horizon | Origines | N | MA3 | Meilleur log-ratio ML |
|---:|---:|---:|---:|---:|
| 1 | 6 | 360 | 7,480 % | 9,059 % (Ridge) |
| 2 | 5 | 300 | 4,932 % | 8,333 % (Ridge) |
| 3 | 4 | 240 | 7,708 % | 9,154 % (Ridge) |
| 4 | 3 | 180 | 7,955 % | 8,686 % (Ridge) |
| 5 | 2 | 120 | 8,761 % | 9,772 % (Ridge) |
| 6 | 1 | 60 | 8,396 % | 8,854 % (Ridge) |

Aucun modèle log-ratio ne bat MA3 sur les horizons évalués. Les horizons 6 à 8 ont trop peu d'origines pour soutenir une conclusion de généralisation.

## 3. Sensibilité aux observations OUTLIER

Le rapport a été recalculé avec et sans les lignes marquées OUTLIER dans les notes de source. En XAF/kg, les erreurs des modèles ML restent supérieures à MA3 dans les deux scénarios. Exemple H1 : sans OUTLIER, MA3 13,096 %, HGB 17,149 %, Ridge 18,529 % ; avec OUTLIER, MA3 13,266 %, HGB 17,237 %, Ridge 20,903 %.

Les flags sont consommés tels qu'ils existent dans les données source ; cette expérience ne prétend pas valider la méthode qui les a générés. Aucun flag ni enregistrement source n'a été modifié.

## 4. Validation des intervalles

Le benchmark de prévision à horizons a terminé avec `intervals_publishable = false`. La calibration empirique nominale à 80 % échoue au contrôle de couverture et/ou de taille minimale sur plusieurs groupes unité/horizon. Aucun intervalle ne doit être présenté comme « calibré à 80 % » dans l'interface sur la base de ces résultats.

## 5. Décision produit et technique

| Élément | Décision |
|---|---|
| Conserver le modèle T+1 actuel | GO |
| Utiliser les données existantes et recalculer lors des rafraîchissements Gold déjà programmés | GO |
| Promouvoir Ridge/HGB log-ratio | NO-GO |
| Publier une prévision multi-mois comme fiable | NO-GO |
| Afficher des intervalles garantis/calibrés à 80 % | NO-GO |
| Présenter le dernier prix observé et des références historiques comme observations, sans les appeler prévisions | GO |

### Changements d'interface à appliquer

- Le statut historique `calibrated_80` ne doit plus produire un libellé qui affirme que l'intervalle est calibré. La couverture hors échantillon n'est pas suffisamment stable.
- Toute fourchette actuelle doit être qualifiée d'indicative et accompagnée de sa limite.
- Les éventuelles projections multi-mois de la PR #173 ne doivent pas être intégrées à la production comme prévisions fiables. Leur publication attendra une validation ultérieure par produit, unité et horizon.
- Aucun nouveau collecteur, aucune table source, aucun scheduler et aucun service supplémentaire.

## 6. Conditions de réouverture du GO multi-horizon

1. Accumuler davantage d'observations réelles dans les unités et variantes concernées.
2. Obtenir un nombre suffisant d'origines temporelles indépendantes par horizon (objectif initial : au moins 24).
3. Battre MA3 et le naïf dernier prix sur exactement les mêmes lignes de test, par unité et famille de produit.
4. Répéter l'analyse avec et sans OUTLIER et vérifier l'absence de fuite temporelle dans les indicateurs d'anomalie.
5. Valider les intervalles par origines successives avant toute mention de calibration.
6. Maintenir un échec de projection facultative isolé du pipeline T+1 et des autres publications Gold.

**Verdict final au 7 décembre 2026 : GO pour conserver et clarifier le socle T+1 ; NO-GO pour promouvoir le ML multi-horizon, la projection six mois comme prévision fiable et les intervalles calibrés.**
