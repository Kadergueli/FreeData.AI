# T+1 et sensibilité aux marqueurs OUTLIER — 7 décembre 2026

## Objet

Mesurer l'effet opérationnel de l'inclusion ou de l'exclusion des observations marquées `OUTLIER` sur le replay du T+1 déployé, sans modifier le modèle ni les données sources.

Le benchmark utilise `run_forecasting_pipeline` inchangé. Il compare deux historiques d'entrée, avec et sans lignes marquées, mais conserve les mêmes origines, le même univers de séries admissibles et les mêmes prix réels du mois cible. Les prix cibles proviennent du snapshot non filtré.

## Périmètre et reproductibilité

- Source : lecture seule de `public.table_public`, transformée avec les règles du benchmark.
- Dernier mois observé du snapshot : **2026-10**.
- Lignes chargées : **51 113**.
- Lignes marquées OUTLIER : **487** (environ **0,95 %**).
- Unités : le replay du modèle déployé est limité à **XAF/kg**, conformément à son périmètre de production.
- Origines T+1 : **8**, de février à septembre 2026.
- Échantillon T+1 apparié : **9 751 observations** dans chacun des deux modes.
- Les valeurs réelles du mois cible sont non filtrées et identiques entre les deux modes.

Workflow de benchmark : [run 47806540456](https://github.com/Kadergueli/FreeData.AI/actions/runs/47806540456).  
CI du commit : [run 47806553719](https://github.com/Kadergueli/FreeData.AI/actions/runs/47806553719).

## Résultat du replay T+1 déployé

| Modèle / traitement | sMAPE (%) | MAE (XAF/kg) | N | Origines |
|---|---:|---:|---:|---:|
| T+1 déployé, OUTLIER exclus | 13,291 | 102,682 | 9 751 | 8 |
| T+1 déployé, OUTLIER inclus | 13,322 | 104,601 | 9 751 | 8 |
| MA3, OUTLIER exclus | **13,060** | 103,034 | 9 751 | 8 |
| MA3, OUTLIER inclus | **13,099** | 105,552 | 9 751 | 8 |
| Dernier prix, OUTLIER exclus | 14,683 | 109,368 | 9 751 | 8 |
| Dernier prix, OUTLIER inclus | 14,683 | 109,368 | 9 751 | 8 |

### Interprétation

1. L'exclusion des OUTLIER améliore légèrement le T+1 : **0,031 point** de sMAPE et **1,919 XAF/kg** de MAE sur cet échantillon.
2. Le gain est faible et ne suffit pas à établir que les marqueurs sont corrects ou qu'une exclusion générale serait préférable.
3. MA3 garde un sMAPE légèrement meilleur que le T+1 déployé dans les deux modes. Le T+1 conserve toutefois une MAE légèrement meilleure que MA3 dans le mode sans OUTLIER.
4. Le dernier prix est identique dans les deux modes sur l'intersection évaluée ; cela indique que les lignes supprimées n'ont pas modifié cette baseline sur ces lignes, pas que les OUTLIER sont sans effet partout.

## Modèles log-ratio multi-horizons

Le benchmark de recherche compare Ridge et HistGradientBoosting à MA3 sur XAF/kg. Le tableau ci-dessous donne le sMAPE global sur toutes les lignes admissibles de chaque horizon, séparément selon le traitement des OUTLIER.

| Horizon | Origines | MA3 sans OUTLIER | Ridge sans OUTLIER | HGB sans OUTLIER | MA3 avec OUTLIER | Ridge avec OUTLIER | HGB avec OUTLIER |
|---:|---:|---:|---:|---:|---:|---:|---:|
| H1 | 8 | **13,096** | 18,529 | 17,149 | **13,266** | 20,903 | 17,237 |
| H2 | 7 | **13,735** | 19,956 | 18,297 | **13,892** | 21,906 | 18,583 |
| H3 | 6 | **14,136** | 20,075 | 18,906 | **14,477** | 22,999 | 19,057 |
| H4 | 5 | **14,445** | 21,148 | 21,813 | **14,674** | 23,985 | 22,054 |
| H5 | 4 | **16,039** | 22,722 | 24,009 | **16,084** | 25,413 | 24,057 |
| H6 | 3 | **17,123** | 28,707 | 32,092 | **16,898** | 32,383 | 30,621 |
| H7 | 2 | **16,136** | 34,361 | 33,658 | **15,735** | 35,569 | 31,172 |
| H8 | 1 | **17,531** | 48,762 | 43,295 | **16,849** | 47,245 | 38,158 |

MA3 obtient le meilleur sMAPE à tous les horizons affichés. Ridge et HGB ne justifient donc aucune promotion. Les horizons H6–H8 restent particulièrement fragiles : ils ne disposent respectivement que de 3, 2 et 1 origines. Leurs scores sont descriptifs et ne constituent pas une preuve de prévisibilité à long terme.

## Limites

- Le test consomme le flag OUTLIER tel qu'il est présent dans les données. Il ne vérifie ni sa méthode de génération, ni la date à laquelle il a été attribué. Une fuite temporelle éventuelle dans le calcul amont n'est donc pas exclue.
- Le test mesure une sensibilité opérationnelle sur un snapshot historique ; il ne prouve pas que les valeurs marquées sont erronées.
- Les résultats agrégés peuvent masquer des effets différents selon les sources, produits, marchés et origines.
- Le replay T+1 ne couvre que XAF/kg.
- Les résultats multi-horizons ne valident pas une prévision fiable à six ou huit mois.
- Les intervalles de prédiction ne sont pas validés par cette expérience.

## Décision

- **GO** : conserver le T+1 déployé sans modification.
- **GO recherche uniquement** : conserver cette analyse comme diagnostic de sensibilité.
- **NO-GO** : modifier globalement la politique OUTLIER, promouvoir Ridge/HGB, publier une prévision multi-horizon comme fiable ou modifier le modèle de production sur la base de ce seul test.

Aucune écriture Supabase, migration, modification de source, changement de registre ML ou déploiement n'a été effectué.
