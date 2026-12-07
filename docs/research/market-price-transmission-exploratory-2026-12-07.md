# Étude exploratoire — relations entre marchés agricoles

Date : 7 décembre 2026  
Branche : `research/market-price-transmission-2026-12-07`  
Périmètre : lecture seule de `public.table_public` dans le projet Supabase FreeData.td.

## 1. Question

Déterminer si les prix d'un même produit évoluent de façon coordonnée entre marchés, si certains écarts de prix persistent, et si des relations temporelles directionnelles méritent une étude plus approfondie.

Cette étude ne cherche pas à démontrer une causalité économique ni à modifier le modèle de prévision T+1.

## 2. Garde-fous

- Requêtes SQL `SELECT` uniquement.
- Aucune écriture Supabase, migration, modification des données sources ou du modèle en production.
- FEWS NET et WFP sont analysés séparément.
- Comparaisons limitées aux prix de détail positifs en XAF/kg.
- Produits/variantes conservés séparément selon leur libellé source.
- Rendements calculés comme variations logarithmiques mensuelles, uniquement lorsque deux observations sont consécutives au calendrier. Une simple succession de lignes ne suffit pas à prouver que deux mois se suivent.
- Une corrélation n'est ni une preuve de transmission de prix, ni une preuve qu'un marché mène un autre.

## 3. Couverture constatée

Dans `public.table_public` :

| Source | Unité | Lignes | Libellés indicateur | Régions brutes | Période |
|---|---:|---:|---:|---:|---|
| FEWS NET | XAF/kg | 12 194 | 432 | 19 | Jan. 2024 – Oct. 2026 |
| WFP | XAF/KG | 35 239 | 26 | 73 | Jan. 2024 – Oct. 2026 |

Les libellés FEWS NET incluent souvent le marché après le dernier séparateur « - ». Les enregistrements sans suffixe de marché ne doivent pas être artificiellement affectés à une ville.

Pour WFP, `region` contient généralement un marché et une province entre parenthèses. Toutefois, des valeurs telles que `N'Djamena (Atrone)` montrent que les parenthèses ne désignent pas toujours nécessairement une province. La normalisation des identifiants de marché doit donc être validée sur les libellés réels avant toute publication.

### Anomalie de liaison et réconciliation WFP

Le chaînage actuel `table_public.id_clean → table_clean.id_raw → table_raw.id` est incohérent pour les lignes WFP :

- Les 35 239 lignes WFP XAF/KG publiées sont reliées à quatre lots `table_raw` (`id_raw` 875, 995, 1141 et 1279), dont les payloads contiennent FEWS NET et World Bank, mais aucun WFP.
- Cinq autres lots bruts WFP existent (`id_raw` 1298 à 1302), contenant 37 263 éléments JSON. Ils ne sont reliés à aucune ligne `table_clean` ni à aucune ligne WFP publiée.
- Une réconciliation par contenu (indicateur, unité, année, mois, valeur et marché normalisé en supprimant le suffixe final entre parenthèses) retrouve 30 720 des 35 239 lignes publiées, soit 87,18 %, avec une correspondance brute unique.
- Les 4 519 lignes restantes (12,82 %) n'ont pas de correspondance unique sur le marché. En ignorant le marché, elles trouvent des valeurs identiques dans les lots, parfois pour plusieurs marchés différents : cela ne permet pas d'attribuer leur géographie de façon sûre.
- Pour le mil WFP, les séries Bagassola (26/26) et Ngouri (33/33) sont intégralement retrouvées dans les lots bruts avec marché, mois et valeur exacts. Les sept prix identiques entre ces deux marchés sont déjà présents dans les payloads WFP ; ils ne sont donc pas créés par le regroupement analytique.

**Interprétation :** les données brutes WFP existent et confirment une grande partie des valeurs publiées, mais la relation de provenance par clé étrangère est incorrecte ou incomplète. Une fraction non négligeable des attributions géographiques demeure ambiguë. Cela ne démontre pas que les prix sont faux ; cela impose de distinguer les observations réconciliées des observations non réconciliées. Aucun changement de base n'a été effectué.

**Conséquence scientifique :** les analyses WFP peuvent continuer uniquement sur le sous-ensemble réconcilié sans ambiguïté de marché. Les 4 519 lignes non réconciliées ne doivent pas servir à des comparaisons géographiques, à des jointures climatiques ou à des réseaux de marchés avant clarification.

### Contrôle de continuité et doublons

Après normalisation provisoire marché-produit-mois :

| Source | Séries | Lignes excédentaires dans les groupes | Séries avec doublons | Mois calendaires manquants dans les séries | Séries complètes entre leur premier et dernier mois |
|---|---:|---:|---:|---:|---:|
| FEWS NET | 419 | 0 | 0 | 387 | 240 |
| WFP | 1 356 | 273 | 17 | 1 668 | 693 |

Pour WFP, les 273 lignes excédentaires sont concentrées dans 17 séries ; les groupes concernés ne contiennent pas plusieurs prix distincts pour un même marché-produit-mois. Un cas récurrent est `Oum Hadjer (Batha)` et `Oum Hadjer (None)`, qui portent la même valeur mensuelle. Cela ressemble à une duplication de localisation/provenance, mais doit être confirmé à la source. L'agrégation utilisée ici est analytique uniquement ; aucune ligne source n'a été modifiée.

Un premier écran agrégé de corrélations brutes a été écarté de l'interprétation finale : il ne contrôlait pas suffisamment les chocs communs au produit et au mois. Les résultats de co-mouvement retenus pour l'analyse sont ceux de la correction leave-two-markets-out présentée en section 4.0.

## 4. Signaux à investiguer — pas des conclusions

### 4.0 Correction pour les mouvements communs du produit

Un second calcul a été effectué sur le mil, le maïs et le sorgho. Pour chaque paire et chaque mois, la variation moyenne des autres marchés du même produit a été calculée en excluant les deux marchés comparés. Les variations de chaque membre de la paire ont ensuite été centrées sur cette référence commune. Il fallait au moins trois autres marchés observés au même mois et 18 mois appariés pour retenir une paire.

| Source | Produit | Paires admissibles | Médiane brute | Médiane après retrait du facteur commun | Moyenne après correction | Paires corrigées ≥ 0,70 |
|---|---|---:|---:|---:|---:|---:|
| FEWS NET | Mil | 276 | 0,535 | 0,046 | 0,042 | 7 |
| FEWS NET | Sorgho | 276 | 0,562 | 0,036 | 0,037 | 10 |
| FEWS NET | Maïs | 210 | 0,422 | -0,004 | 0,048 | 7 |
| WFP | Mil | 1 770 | 0,417 | -0,018 | 0,031 | 106 |
| WFP | Maïs blanc | 1 378 | 0,565 | -0,044 | 0,015 | 118 |
| WFP | Sorgho rouge | 405 | 0,622 | -0,022 | 0,018 | 15 |

Ces résultats sont descriptifs, sans test d'hypothèse ni correction des comparaisons multiples. Les paires partagent des marchés et ne sont pas indépendantes. La chute de la médiane après retrait du facteur commun suggère que la co-évolution brute est largement commune au produit et au mois ; elle ne valide pas une transmission bilatérale. Pour WFP, ce premier benchmark porte sur la table publiée entière ; il devra être recalculé sur les seules lignes dont le marché est réconcilié avec les lots bruts (87,18 % des lignes XAF/KG, tous produits confondus).

### 4.1 Candidats à auditer — pas à publier

- FEWS NET, mil : Bagasola–Bol (corrélation corrigée 0,952 sur 33 variations), Bol–Mao (0,925) et Bagasola–Mao (0,922). Les corrélations corrigées par année restent élevées pour Bagasola–Bol (0,972 en 2024, 0,938 en 2025, 0,898 en 2026) et Bol–Mao (0,916, 0,946, 0,957). Ces trois marchés sont proches géographiquement dans la zone du Lac ; la proximité spatiale peut contribuer à leur co-mouvement, sans démontrer des échanges.
- WFP, mil : Bagassola–Ngouri présente une corrélation corrigée de 0,988 sur 25 variations ; les corrélations annuelles sont 0,987 en 2025 (12 variations) et 0,958 en 2026 (10 variations). Sept des 26 mois de prix bruts appariés ont exactement la même valeur. Les 26 observations Bagassola et les 33 observations Ngouri ont toutes été retrouvées dans les lots bruts WFP avec le marché, le mois et la valeur exacts. Les sept égalités sont donc déjà présentes dans les données brutes WFP ; elles ne sont pas introduites par l'agrégation analytique. Elles peuvent refléter une égalité réelle ou une pratique de collecte/source, à éclaircir sans présumer d'une duplication.
- FEWS NET, les séries de millet de N'Djamena (Dembe, Atrone et Marché A Mil) ont des corrélations corrigées comprises entre 0,986 et 0,997 sur 33 variations et des résultats annuels très élevés. Avec les valeurs identiques déjà observées dans certaines paires, elles doivent être considérées comme un groupe de contrôle de qualité prioritaire avant toute interprétation économique.


### 4.2 Incohérence géographique FEWS NET à N'Djamena

Le contrôle croisé du suffixe marché dans `indicateur` et du champ `region` identifie trois séries FEWS NET de 516 lignes chacune :
- `N'Djamena, Atrone` → région `N'Djamena` ;
- `N'Djamena, Dembe` → région `N'Djamena` ;
- `N'Djamena, Mil` → région `Ouaddai`.

Le contrôle du lot brut lié (`table_raw.id = 862`) renforce le doute : après décodage des éléments JSON stockés sous forme de chaînes, ce lot contient 5 184 éléments FEWS NET couvrant neuf régions (Batha, Chari-Baguirmi, Kanem, Lac, Logone Oriental, Mayo-Kebbi Est, Ouaddai, Salamat et Wadi Fira). Aucun indicateur brut ne porte le suffixe `N'Djamena, Mil`. Sur les 516 lignes publiées de cette série, aucune ne trouve une correspondance brute sur le même libellé de marché, produit, mois et valeur. Quelques valeurs se retrouvent dans d'autres marchés du même produit, mais ces correspondances sont rares et ne permettent pas de réattribuer les observations.

**Interprétation :** la série `N'Djamena, Mil` est une anomalie de marché/provenance majeure. Elle ne doit être utilisée ni pour les corrélations géographiques, ni pour les jointures climatiques, ni pour un apprentissage marché-spécifique avant vérification de la source originale. Ne pas la reclasser arbitrairement en Ouaddai ou N'Djamena.

### 4.3 Séries presque parallèles

- FEWS NET, maïs : N'Djamena-Dembe et N'Djamena-Mil présentent une corrélation de prix bruts de 0,999 sur 34 mois. L'écart absolu moyen est d'environ 1,83 XAF/kg et 9 mois ont exactement la même valeur enregistrée. Les corrélations des variations par sous-période sont 0,999 (11 observations en 2024), 0,978 (12 en 2025) et 0,999 (10 en 2026).
- WFP, maïs blanc : Bedjondo et Peni présentent une corrélation de prix bruts de 0,999 sur 26 mois et un écart absolu moyen d'environ 6,16 XAF/kg. La sous-période 2024 ne contient que 3 variations ; les corrélations par sous-période ne sont donc pas une validation historique suffisante.

Ces exemples peuvent refléter une forte co-évolution, des chocs communs, des pratiques de collecte proches ou des valeurs copiées/arrondies. Pour FEWS NET, les neuf valeurs mensuelles identiques imposent un contrôle de provenance avant d'utiliser cette paire comme preuve de transmission.

### 4.3 Corrélations élevées généralisées

Les corrélations élevées observées dans de nombreuses paires peuvent être influencées par des chocs nationaux, la saisonnalité, l'inflation commune, les ruptures de collecte et la couverture variable des marchés. La transformation en variations logarithmiques réduit certains effets de tendance, mais ne supprime pas automatiquement les facteurs communs ni les dépendances entre tests.

### 4.4 Relations directionnelles

Les premières explorations à décalage d'un mois ne fournissent pas encore de preuve directionnelle exploitable. Les résultats doivent être recalculés après validation des identifiants de marché, sur un protocole préspécifié, avec un contrôle des tests multiples et une séparation temporelle. Aucun marché ne doit être présenté comme « leader » à ce stade.

### 4.6 Benchmark WFP recalculé sur les lignes réconciliées

Le benchmark WFP a été recalculé en ne conservant que les lignes ayant une correspondance unique dans les lots bruts WFP sur le produit, le marché normalisé, le mois et la valeur. Couverture du sous-ensemble ciblé :

| Produit | Lignes publiées | Lignes réconciliées | Marchés publiés | Marchés avec au moins une ligne réconciliée |
|---|---:|---:|---:|---:|
| Mil | 1 853 | 1 603 (86,5 %) | 70 | 62 |
| Maïs blanc | 1 548 | 1 338 (86,4 %) | 58 | 50 |
| Sorgho rouge | 1 340 | 1 161 (86,6 %) | 66 | 58 |

Après calcul des variations mensuelles et retrait du facteur commun estimé sur au moins trois autres marchés :

| Produit | Paires admissibles (≥18 mois) | Marchés dans ces paires | Médiane brute | Médiane corrigée | Moyenne corrigée | Paires corrigées ≥ 0,70 |
|---|---:|---:|---:|---:|---:|---:|
| Mil | 1 326 | 51 | 0,431 | 0,000 | 0,033 | 77 |
| Maïs blanc | 1 035 | 45 | 0,545 | -0,027 | 0,016 | 97 |
| Sorgho rouge | 276 | 23 | 0,619 | 0,000 | 0,025 | 10 |

Le constat reste similaire : après retrait du mouvement commun du produit, la corrélation médiane entre marchés est proche de zéro. Les paires corrigées élevées restent des candidates à examiner, sans signification statistique établie ni correction des comparaisons multiples. Ce calcul ne valide pas les 4 519 lignes WFP non réconciliées.

### 4.7 Diagnostic des lignes WFP sans correspondance exacte de marché

Pour les trois céréales ci-dessus, une recherche secondaire a été faite sur les mêmes produit, unité, mois et valeur, mais en autorisant un autre libellé de marché dans les payloads bruts :

- 574 lignes publiées ont exactement un autre marché candidat dans le brut. Les cas dominants sont des variantes orthographiques/diacritiques : Kelo/Kélo (85), Mbainamar/Mbaïnamar (79), Mbaibokoum/Mbaïbokoum (74), Lai/Laï (71), Oum Hadjer/Oumhadjer (63), ainsi que des variantes d'apostrophes/capitalisation à N'Djamena.
- 136 lignes ont deux candidats ou plus ; elles ne peuvent pas être attribuées automatiquement. Exemples : Mbaibokoum avec Mbaïbokoum et Mbaïnamar, Oum Hadjer avec Massaguet et Oumhadjer, ou Laï avec plusieurs marchés.
- Les autres lignes de ces trois produits ne trouvent pas de correspondance par valeur et mois dans les lots WFP sous l'indicateur correspondant.

**Interprétation :** les 574 cas à candidat unique sont compatibles avec un problème de normalisation des noms, mais ne constituent pas une preuve suffisante pour réécrire les identifiants historiques. Les 136 cas multi-candidats sont géographiquement ambigus. Il faut une table de correspondance vérifiée par la source ou un référentiel de marchés existant avant de les réconcilier. Aucun alias n'a été écrit en base.

### 4.8 Stabilité temporelle des relations FEWS NET

Un test de stabilité a été exécuté sur les prix FEWS NET publiés en XAF/kg pour le mil, le maïs et le sorgho rouge. La série « N'Djamena, Mil » a été exclue. Les prix ont été agrégés par marché et mois, transformés en variations logarithmiques mensuelles ; les variations du facteur commun produit-mois ont été retirées, avec au moins cinq autres marchés disponibles pour estimer ce facteur.

Les paires sont retenues si elles ont au moins 24 mois communs, dont au moins 8 variations en 2024, 8 en 2025 et 7 en 2026. Le dernier mois disponible est octobre 2026 ; la fenêtre 2026 ne contient donc que neuf variations mensuelles au maximum.

| Produit | Paires testables | Corrélations de même signe absentes ? | Paires avec corrélation ≥0,50 dans chacune des 3 fenêtres | Paires avec au moins un changement de signe |
|---|---:|---:|---:|---:|
| Mil | 253 | 70 | 9 | 183 |
| Sorgho rouge | 253 | 113 | 9 | 140 |
| Maïs | 190 | 46 | 4 | 144 |

Les médianes des corrélations corrigées par période sont :
- Mil : 0,012 (2024), 0,050 (2025), 0,002 (2026).
- Sorgho rouge : 0,035 (2024), 0,035 (2025), 0,032 (2026).
- Maïs : 0,041 (2024), 0,048 (2025), -0,055 (2026).

Quelques paires restent fortement corrélées dans les trois fenêtres, par exemple Atrone–Dembe pour le maïs (0,989 ; 0,989 ; 0,987) et le mil (0,983 ; 0,999 ; 0,987). Ces deux marchés sont des marchés intra-N'Djamena : leur proximité géographique et leur possible exposition commune rendent ce résultat descriptif, pas une preuve de transmission entre régions. D'autres candidats incluent Mao–Moussoro pour le sorgho (0,975 ; 1,000 ; 0,984), mais ils doivent être vérifiés indépendamment.

**Interprétation :** la majorité des relations changent de signe selon les périodes ; les corrélations médianes corrigées sont proches de zéro. Quelques relations stables sont candidates à une analyse plus fine, mais les nombreuses paires testées créent un risque de faux positifs. La fenêtre 2026 est courte, et la traçabilité brute complète de toutes les séries FEWS NET (hors anomalie N'Djamena déjà identifiée) n'a pas encore été établie. Ce test ne suffit donc pas à construire un réseau de marchés fiable, à désigner un marché leader, ni à prévoir la direction des prix.

## 5. Protocole recommandé pour la suite

### Étape A — fiabiliser l'identité et la continuité

1. Construire une table de correspondance analytique non persistée entre libellés source, marché, province et identifiant canonique.
2. Vérifier les cas ambigus de N'Djamena et les marchés ayant plusieurs libellés.
3. Détecter les doublons exacts, quasi-doublons, valeurs identiques et ruptures de série.
4. Mesurer les mois manquants par marché-produit ; ne jamais calculer un rendement sur un intervalle de deux mois ou plus comme s'il s'agissait d'un rendement mensuel.

### Étape B — mesurer la co-évolution sans surinterprétation

1. Comparer les variations logarithmiques et les changements de prix après retrait des effets communs produit-mois.
2. Rapporter le nombre de mois réellement appariés, les intervalles de confiance et la stabilité par sous-période.
3. Comparer les résultats sur des intersections constantes de marchés et de mois.
4. Distinguer les marchés d'une même ville des marchés de provinces différentes.

### Étape C — tester les écarts et la direction

1. Mesurer les écarts absolus et relatifs, leur dispersion et leur persistance.
2. Tester la stabilité des écarts uniquement si la longueur et la qualité des séries le permettent.
3. Étudier les décalages de 1 mois comme analyse exploratoire, avec correction pour comparaisons multiples et validation hors période.
4. Ne pas conclure à une transmission causale ou à un flux commercial sans données de transport, de stocks, de volumes ou de flux commerciaux.

## 6. Décision provisoire

**GO recherche** : poursuivre l'audit des identifiants, doublons, continuité et écarts de prix ; construire ensuite un benchmark robuste de co-mouvement.

**NO-GO produit pour le moment** : ne pas ajouter de réseau de marchés, d'alertes de transmission ou de prédiction directionnelle dans FreeData.AI à partir de ces seules corrélations exploratoires.

La valeur produit potentielle, si les tests résistent, serait une surveillance des marchés : marchés historiquement synchronisés, écarts inhabituels et changements de co-mouvement. Ce serait une couche d'analyse descriptive fondée sur les données existantes, pas un nouveau collecteur ni un nouveau modèle de prévision.

## 7. Reproductibilité et limites

Les chiffres ci-dessus proviennent de requêtes SQL exploratoires exécutées directement sur les tables existantes. Les normalisations de noms sont provisoires et doivent être validées avant de transformer ces agrégats en résultats scientifiques finaux. Le rapport ne constitue pas encore un benchmark reproductible automatisé ; aucune donnée n'a été exportée ou modifiée dans la base.

## 8. Vérification brute et test directionnel des paires candidates

### 8.1 Réconciliation avec les lots bruts FEWS NET

Les paires candidates ont été contrôlées directement contre les trois lots bruts FEWS NET existants (IDs 1295–1297). Pour huit séries (Atrone, Dembe, Mao et Moussoro sur les produits concernés), les 34 mois de janvier 2024 à octobre 2026 sont présents à la fois dans le brut et dans les données publiées. Les écarts absolus brut/publication ne dépassent pas 0,005 XAF/kg, cohérents avec un arrondi au centième. Il n'y a donc pas d'indice de décalage de marché ou de mois pour ces huit séries. Cette vérification ciblée ne résout pas la provenance des autres séries FEWS NET.

### 8.2 Corrélations contemporaines et décalages

Les variations logarithmiques mensuelles ont été calculées après contrôle de continuité. Pour chaque paire, le facteur commun du produit-mois a été estimé à partir des autres marchés, en excluant les deux marchés de la paire. Le décalage est défini comme suit : +1 signifie que la variation du marché A au mois t est comparée à celle du marché B au mois t+1 ; -1 signifie que B précède A d'un mois.

| Produit / paire | Corrélation simultanée (0) | A mène B (+1) | B mène A (-1) |
|---|---:|---:|---:|
| Maïs — Atrone / Dembe | 0,986 | 0,102 | 0,154 |
| Mil — Atrone / Dembe | 0,986 | -0,189 | -0,290 |
| Sorgho rouge — Atrone / Dembe | 0,945 | -0,264 | -0,200 |
| Maïs — Mao / Moussoro | 0,269 | 0,046 | -0,290 |
| Mil — Mao / Moussoro | 0,242 | 0,260 | -0,388 |
| Sorgho rouge — Mao / Moussoro | 0,984 | -0,284 | -0,281 |

Les paires Atrone–Dembe ont des corrélations contemporaines élevées sur les trois fenêtres annuelles :
- Maïs : 0,993 (2024), 0,985 (2025), 0,987 (2026).
- Mil : 0,984, 0,978, 0,999.
- Sorgho rouge : 0,992, 0,864, 0,988.

Mais les corrélations à +1 et -1 mois restent faibles ou changent de signe selon les années. Cela décrit une forte synchronisation contemporaine entre deux marchés de la même ville, pas un marché leader.

Mao–Moussoro présente une autre configuration :
- Le sorgho rouge reste très synchronisé à t (0,964 ; 0,983 ; 1,000 par année), mais aucune relation décalée ne reste forte et stable.
- Le mil change fortement de relation contemporaine selon les années (0,883 ; -0,643 ; -0,115).
- Le maïs est faiblement lié en 2024–2025 (0,224 ; 0,183), avec une corrélation plus élevée en 2026 (0,763), sur une fenêtre courte.

### 8.3 Écarts de prix et risque de duplication

Les prix ne sont pas des copies exactes : aucune paire ne présente 34 prix mensuels identiques. Atrone–Dembe a néanmoins des niveaux proches (corrélations de niveaux 0,989–0,997 ; écart absolu moyen d'environ 4,71 à 8,22 XAF/kg selon le produit). Mao–Moussoro présente des écarts plus importants pour le maïs et le mil (44,98 et 36,28 XAF/kg en moyenne), mais un écart plus faible pour le sorgho rouge (12,37 XAF/kg).

### 8.4 Décision actualisée

**NO-GO directionnel :** aucun des tests ne désigne de manière stable un marché qui précède l'autre. Les corrélations contemporaines élevées peuvent refléter des chocs communs, une proximité géographique ou des mécanismes de marché partagés. Elles ne démontrent ni transmission, ni causalité, ni capacité prédictive.

**GO descriptif limité :** les marchés Atrone et Dembe peuvent être étudiés comme paire intra-urbaine synchronisée ; Mao et Moussoro comme paire à écarts variables selon le produit. Avant toute proposition produit, il faut reproduire ces résultats sur un plus grand nombre de paires pré-enregistrées, corriger les comparaisons multiples et valider sur une période tenue à l'écart. Les fenêtres annuelles comportent seulement 9 à 12 observations de variations et restent exploratoires.

Aucune donnée Supabase n'a été modifiée ; aucune fonctionnalité, API, table, modèle ou interface de production n'a été créée ou changée.


## 9. Écran statistique contrôlé et validation temporelle

### 9.1 Protocole

Un nouveau test a été exécuté en lecture seule sur les séries FEWS NET de mil, maïs et sorgho rouge, en XAF/kg, de janvier 2024 à octobre 2026.

- Les marchés sont extraits du suffixe du libellé indicateur ; les produits restent séparés.
- Les rendements sont des variations logarithmiques mensuelles ; les mois non consécutifs sont exclus.
- La série suspecte « N'Djamena, Mil » est exclue.
- Pour chaque paire et chaque mois, le facteur commun est estimé sur les autres marchés du même produit, en excluant les deux marchés comparés. Au moins cinq marchés de contrôle doivent être présents.
- La période de découverte est janvier 2024–décembre 2025 ; janvier–octobre 2026 est tenu à l'écart comme validation temporelle.
- Une paire doit avoir au moins 18 observations de découverte et 7 observations de validation.
- 696 paires satisfont ces critères : 190 maïs, 253 mil et 253 sorgho.
- Pour limiter le risque lié aux 696 comparaisons, un écran de Bonferroni conservateur a été appliqué à la statistique de Fisher transformée. Le seuil normal utilisé est z = 4,524 pour un risque familial de 5 % et 696 tests. C'est un écran de sélection, pas une preuve définitive : il repose sur l'approximation d'observations indépendantes et ne corrige pas explicitement l'autocorrélation temporelle.

### 9.2 Résultats agrégés

| Produit | Paires testables | |r| découverte ≥0,50 | Écran Bonferroni franchi | Signe stable 2024 et 2025 | Réplication 2026 (même signe et |r| ≥0,50) |
|---|---:|---:|---:|---:|---:|
| Maïs | 190 | 11 | 2 | 2 | 2 |
| Mil | 253 | 30 | 5 | 5 | 5 |
| Sorgho rouge | 253 | 86 | 10 | 10 | 4 |
| **Total** | **696** | **127** | **17** | **17** | **11** |

La sélection découverte/validation réduit fortement le nombre de relations qui paraissaient fortes dans la période de découverte : 17 paires franchissent l'écran conservateur et gardent le même signe en 2024 et 2025 ; 11 conservent également ce signe avec une corrélation absolue d'au moins 0,50 sur la période 2026 tenue à l'écart.

### 9.3 Paires qui passent les trois filtres

Les valeurs ci-dessous sont les corrélations des variations logarithmiques après retrait du facteur commun leave-two-markets-out. Les périodes 2024 et 2025 sont dans la découverte ; 2026 est le holdout.

| Produit | Marchés | 2024 | 2025 | Découverte combinée | 2026 (n=10) |
|---|---|---:|---:|---:|---:|
| Maïs | Bodo–Peni | 0,842 | 0,999 | 0,928 | 0,749 |
| Maïs | N'Djamena Atrone–Dembe | 0,993 | 0,985 | 0,988 | 0,987 |
| Mil | Abeche–Adre | 0,834 | 0,982 | 0,885 | 0,574 |
| Mil | Bagasola–Bol | 0,972 | 0,938 | 0,955 | 0,898 |
| Mil | Bagasola–Mao | 0,897 | 0,982 | 0,942 | 0,742 |
| Mil | Bol–Mao | 0,916 | 0,946 | 0,929 | 0,957 |
| Mil | N'Djamena Atrone–Dembe | 0,984 | 0,978 | 0,981 | 0,999 |
| Sorgho rouge | Bodo–Moundou | 0,554 | 0,936 | 0,820 | 0,566 |
| Sorgho rouge | Kelo–Moundou | 0,764 | 0,905 | 0,878 | 0,607 |
| Sorgho rouge | Mao–Moussoro | 0,964 | 0,983 | 0,975 | 1,000 |
| Sorgho rouge | N'Djamena Atrone–Dembe | 0,992 | 0,864 | 0,917 | 0,988 |

### 9.4 Interprétation et limites

- Le résultat est plus encourageant qu'une simple corrélation sur toute la période : onze paires ont conservé un co-mouvement élevé dans la fenêtre tenue à l'écart.
- Les paires intra-N'Djamena Atrone–Dembe restent très synchronisées, mais elles représentent deux marchés de la même ville et ne démontrent pas une transmission entre provinces.
- Bagasola–Bol et Bagasola–Mao pour le mil, ainsi que Mao–Moussoro pour le sorgho, méritent une validation économique et géographique indépendante.
- Le sorgho montre davantage de corrélations fortes en découverte, mais seulement quatre des dix paires filtrées se répliquent au seuil retenu en 2026.
- Les dix variations disponibles en 2026 restent une fenêtre courte. Une corrélation parfaite sur dix points peut survenir avec des séries très synchrones sans relation causale.
- Le retrait d'un facteur commun estimé sur les autres marchés réduit les chocs partagés, mais ne supprime pas tous les facteurs communs ni l'autocorrélation. Le seuil de Fisher/Bonferroni est donc un filtre conservateur approximatif ; il ne remplace pas un bootstrap par blocs ou une inférence robuste à la dépendance temporelle.
- Le holdout 2026 n'est plus totalement indépendant si les mêmes résultats sont réutilisés pour choisir les paires à présenter. Une confirmation future sur de nouvelles observations sera nécessaire avant toute publication produit.

### 9.5 Décision actualisée

**GO recherche ciblée :** conserver ces onze paires comme candidats descriptifs à suivre, avec priorité aux paires interurbaines Bagasola–Bol, Bagasola–Mao, Mao–Moussoro, Bodo–Peni, Bodo–Moundou et Kelo–Moundou.

**NO-GO produit et prédiction :** ne pas encore créer de réseau de marchés, d'alerte automatique de transmission, de marché leader, ni de variable de prévision fondée sur ces corrélations. Il faut d'abord une validation robuste à l'autocorrélation (bootstrap par blocs), un contrôle de provenance plus large et une nouvelle fenêtre temporelle indépendante.

Aucune donnée Supabase n'a été modifiée. Aucun modèle, endpoint, table, service, scheduler ou écran de production n'a été créé ou modifié.


## 10. Bootstrap par blocs des onze paires candidates

Un bootstrap circulaire par blocs de trois mois a été appliqué aux onze paires retenues en section 9, séparément sur la période de découverte (23 variations mensuelles) et sur le holdout 2026 (10 variations). Chaque distribution repose sur 2 000 réplications ; les intervalles ci-dessous sont les quantiles empiriques 2,5 % et 97,5 % des corrélations rééchantillonnées.

| Produit | Marchés | Corrélation holdout observée | IC bootstrap 95 % (2026) |
|---|---|---:|---:|
| Maïs | Bodo–Peni | 0,749 | [0,040 ; 0,931] |
| Maïs | N'Djamena Atrone–Dembe | 0,987 | [0,983 ; 0,998] |
| Mil | Abeche–Adre | 0,574 | [0,321 ; 0,983] |
| Mil | Bagasola–Bol | 0,898 | [0,859 ; 0,997] |
| Mil | Bagasola–Mao | 0,742 | [0,579 ; 0,989] |
| Mil | Bol–Mao | 0,957 | [0,852 ; 0,998] |
| Mil | N'Djamena Atrone–Dembe | 0,999 | [0,998 ; 1,000] |
| Sorgho rouge | Bodo–Moundou | 0,566 | [-0,229 ; 0,976] |
| Sorgho rouge | Kelo–Moundou | 0,607 | [0,470 ; 0,889] |
| Sorgho rouge | Mao–Moussoro | 1,000 | [1,000 ; 1,000] |
| Sorgho rouge | N'Djamena Atrone–Dembe | 0,988 | [0,964 ; 0,998] |

Dix intervalles sur onze restent entièrement positifs ; Bodo–Moundou pour le sorgho est le seul intervalle qui recouvre zéro. Cela renforce le constat de co-mouvement pour plusieurs paires, notamment les marchés du Lac pour le mil et Mao–Moussoro pour le sorgho. Les bornes très serrées de certaines paires ne doivent toutefois pas être interprétées comme une précision élevée : dix observations de validation restent peu nombreuses, et certaines séries peuvent être presque colinéaires.

**Limites du bootstrap :** blocs circulaires de longueur trois, échantillon très court, sélection préalable des onze paires sur la découverte et validation 2026 déjà observée. Le bootstrap quantifie la sensibilité au rééchantillonnage temporel, mais ne supprime ni les facteurs communs résiduels, ni les biais de sélection, ni les problèmes de provenance. Les intervalles ne démontrent aucune transmission causale.

**Décision :** GO pour une surveillance descriptive expérimentale en recherche uniquement ; NO-GO pour une fonctionnalité utilisateur, une alerte automatique ou une variable prédictive. Une validation future sur de nouveaux mois et une étude des mécanismes économiques restent nécessaires. Aucun changement Supabase ou production.


## 11. Réconciliation des onze paires candidates avec les lots bruts FEWS NET les plus récents

Un contrôle complémentaire a été effectué sur les trois lots bruts FEWS NET les plus récents disponibles dans `public.table_raw` : IDs 1295, 1296 et 1297 (collecte du 6 décembre 2026). Les objets JSON bruts ont été comparés aux lignes publiées par produit, libellé exact du marché, mois et valeur, avec une tolérance maximale de 0,005 XAF/kg pour tenir compte de l'arrondi.

Les 18 séries de marché utilisées par les onze paires candidates sont toutes réconciliées :

- 18/18 séries couvrent les 34 mois de janvier 2024 à octobre 2026.
- 612/612 observations publiées (18 × 34) trouvent exactement une observation brute du même marché, produit et mois, avec valeur à 0,005 XAF/kg près.
- Aucun mois sans correspondance sur les 18 séries.
- Aucun mois avec plusieurs candidats bruts pour le même marché-produit-mois.
- Aucune divergence de région entre le champ `region` publié et le champ `region` du payload brut.
- L'écart maximal observé entre prix brut et prix publié est de 0,005 XAF/kg.

### 11.1 Détail par série

| Produit | Marché | Région | Mois publiés | Mois réconciliés | Écart maximal (XAF/kg) |
|---|---|---|---:|---:|---:|
| Maïs | Bodo | Logone Oriental | 34 | 34 | 0,004549 |
| Maïs | Peni | Mandoul | 34 | 34 | 0,004750 |
| Maïs | N'Djamena, Atrone | N'Djamena | 34 | 34 | 0,005000 |
| Maïs | N'Djamena, Dembe | N'Djamena | 34 | 34 | 0,005000 |
| Mil | Abeche | Ouaddai | 34 | 34 | 0,004615 |
| Mil | Adre | Ouaddai | 34 | 34 | 0,005000 |
| Mil | Bagasola | Kanem | 34 | 34 | 0,005000 |
| Mil | Bol | Lac | 34 | 34 | 0,004615 |
| Mil | Mao | Kanem | 34 | 34 | 0,004615 |
| Mil | N'Djamena, Atrone | N'Djamena | 34 | 34 | 0,005000 |
| Mil | N'Djamena, Dembe | N'Djamena | 34 | 34 | 0,004776 |
| Sorgho rouge | Bodo | Logone Oriental | 34 | 34 | 0,004211 |
| Sorgho rouge | Kelo | Tandjile | 34 | 34 | 0,005000 |
| Sorgho rouge | Moundou | Logone Oriental | 34 | 34 | 0,004852 |
| Sorgho rouge | Mao | Kanem | 34 | 34 | 0,004878 |
| Sorgho rouge | Moussoro | Barh el Gazel | 34 | 34 | 0,004320 |
| Sorgho rouge | N'Djamena, Atrone | N'Djamena | 34 | 34 | 0,005000 |
| Sorgho rouge | N'Djamena, Dembe | N'Djamena | 34 | 34 | 0,004750 |

### 11.2 Conséquence sur l'interprétation

Ce contrôle réduit fortement le risque que les onze candidats soient issus d'une erreur de jointure ou d'une attribution géographique incohérente dans les données publiées. Il confirme la concordance des valeurs publiées avec les payloads bruts FEWS NET récents pour ces séries précises.

Il ne prouve pas que la collecte FEWS NET elle-même est exempte d'erreurs, que les prix sont indépendamment observés, ni qu'il existe une transmission économique entre les marchés. Les marchés Atrone et Dembe restent deux marchés de la même ville ; leur synchronisation ne doit pas être interprétée comme une relation interprovinciale.

**Décision mise à jour :** GO pour poursuivre l'analyse descriptive de ces onze paires, maintenant réconciliées avec le brut ; NO-GO pour une fonctionnalité de transmission, un indicateur de marché leader ou une variable prédictive. Les prochaines étapes doivent porter sur la stabilité hors échantillon future, la sensibilité aux marchés de contrôle et l'interprétation économique/spatiale des paires interurbaines.

Requêtes Supabase exclusivement en lecture seule ; aucun enregistrement, schéma, modèle ou service de production modifié.



## 12. Sensibilité des onze paires au choix des marchés de contrôle

### 12.1 Protocole

Une analyse complémentaire en lecture seule a été exécutée sur `public.v_clean_markets`, source FEWS NET uniquement, unité XAF/kg, produits maïs (`Maize (Corn)`), mil (`Millet`) et sorgho rouge (`Sorghum (red)`).

- Les prix mensuels sont transformés en variations logarithmiques ; une variation n'est conservée que si les deux mois sont consécutifs.
- Les onze paires de la section 9 sont conservées sans nouvelle sélection.
- Pour chaque paire et chaque mois, le facteur commun est calculé sur les autres marchés du même produit, en excluant les deux marchés de la paire ; au moins cinq marchés de contrôle sont exigés.
- Trois variantes sont comparées : facteur commun calculé par moyenne, par médiane, puis moyenne après retrait successif de chaque marché de contrôle (leave-one-control-out), avec au moins cinq contrôles restants.
- Les résultats sont séparés entre découverte (2024–2025, 23 variations mensuelles) et holdout déjà observé (janvier–octobre 2026, 10 variations mensuelles).
- Un contrôle préalable confirme l'absence de doublons marché-produit-mois dans les trois séries de produits et l'unité retenues.

Le leave-one-control-out mesure la dépendance à un contrôle individuel. Il ne constitue pas un nouveau holdout et ne corrige pas la sélection initiale des onze paires.

### 12.2 Résultats agrégés

Les onze paires conservent une corrélation résiduelle positive dans toutes les variantes de retrait individuel, en découverte comme en holdout. Les plages ci-dessous correspondent au minimum et au maximum des corrélations leave-one-control-out ; les valeurs sont arrondies à trois décimales.

| Produit | Paire | Découverte : plage LOO | Holdout 2026 : plage LOO |
|---|---|---:|---:|
| Maïs | Bodo–Peni | [0,926 ; 0,931] | [0,735 ; 0,778] |
| Maïs | Atrone–Dembe | [0,987 ; 0,989] | [0,986 ; 0,989] |
| Mil | Abeche–Adre | [0,883 ; 0,891] | [0,545 ; 0,611] |
| Mil | Bagasola–Bol | [0,953 ; 0,958] | [0,877 ; 0,916] |
| Mil | Bagasola–Mao | [0,940 ; 0,947] | [0,692 ; 0,778] |
| Mil | Bol–Mao | [0,926 ; 0,936] | [0,948 ; 0,963] |
| Mil | Atrone–Dembe | [0,979 ; 0,982] | [0,999 ; 0,999] |
| Sorgho rouge | Bodo–Moundou | [0,811 ; 0,831] | [0,541 ; 0,584] |
| Sorgho rouge | Kelo–Moundou | [0,868 ; 0,884] | [0,587 ; 0,626] |
| Sorgho rouge | Mao–Moussoro | [0,974 ; 0,978] | [1,000 ; 1,000] |
| Sorgho rouge | Atrone–Dembe | [0,907 ; 0,924] | [0,988 ; 0,989] |

Les corrélations obtenues avec le facteur médian sont également positives pour les onze paires. Sur le holdout, elles sont respectivement de 0,828 et 0,987 pour le maïs ; 0,540, 0,944, 0,839, 0,970 et 0,999 pour le mil ; 0,657, 0,676, 1,000 et 0,987 pour le sorgho rouge.

### 12.3 Vérification du résultat Mao–Moussoro (sorgho rouge)

La valeur 1,000 affichée à trois décimales ne correspond pas à une identité exacte des variations. Sur les dix mois du holdout 2026, la corrélation des rendements logarithmiques bruts est de 0,999881. L'écart absolu entre les rendements mensuels des deux marchés varie de 0,000007 à 0,005552. Les niveaux de prix restent distincts : les séries publiées couvrent 34 mois chacune, avec des prix observés différents.

Le résultat indique donc un co-mouvement presque parfait sur cette courte fenêtre, et non une duplication exacte des prix ou des rendements. Il reste nécessaire d'étudier les facteurs économiques communs, la proximité des marchés et les mécanismes de collecte avant toute interprétation.

### 12.4 Interprétation et décision

- La stabilité du signe après retrait individuel de chaque contrôle rend moins probable qu'un seul marché de contrôle explique les onze corrélations.
- La médiane donne des résultats proches ou parfois supérieurs à la moyenne, ce qui indique que le choix de l'estimateur du facteur commun ne renverse pas le constat.
- Les paires du mil Bagasola–Bol, Bagasola–Mao et Bol–Mao, ainsi que Bodo–Peni pour le maïs, conservent des corrélations positives substantielles sur le holdout, mais seulement dix observations sont disponibles.
- Les paires Atrone–Dembe demeurent intra-urbaines et ne doivent pas être présentées comme des liens interprovinciaux.
- Les corrélations Mao–Moussoro du sorgho sont presque parfaites, mais les prix et les rendements ne sont pas identiques ; ce résultat mérite une investigation économique indépendante plutôt qu'une interprétation causale.

**Décision :** GO pour poursuivre la recherche descriptive sur les onze paires. Cette sensibilité améliore la robustesse au choix des contrôles, mais ne résout ni l'autocorrélation, ni la dépendance spatiale, ni la sélection des paires, ni l'absence d'un nouveau holdout postérieur à octobre 2026. NO-GO pour un indicateur utilisateur de transmission, un marché leader, une alerte automatique ou une variable prédictive.

Toutes les requêtes Supabase ont été en lecture seule. Aucun enregistrement, schéma, modèle, endpoint, scheduler ou service de production n'a été modifié.


## 13. Contrôle géographique : marchés intra-province et inter-provinces

### 13.1 Disponibilité et limites géographiques

L'inspection du schéma Supabase n'a identifié aucune table de coordonnées géographiques pour les marchés FEWS NET. La vue `public.v_clean_markets` fournit le nom du marché et la province, mais pas latitude/longitude. L'analyse utilise donc uniquement la province comme proxy géographique : elle ne mesure ni distance routière, ni distance à vol d'oiseau, ni temps de transport.

Sur les séries FEWS NET retenues (XAF/kg, maïs, mil, sorgho rouge, janvier 2024–octobre 2026), chaque couple produit-marché conserve une seule étiquette de province dans la fenêtre observée. Aucun marché avec plusieurs étiquettes de province n'a été détecté.

### 13.2 Protocole

- Recalcul des variations logarithmiques mensuelles, uniquement entre deux mois consécutifs.
- Calcul, pour chaque mois et produit, d'un facteur commun moyen sur les autres marchés, en excluant les deux marchés de la paire ; au moins cinq marchés de contrôle sont requis.
- Corrélation des variations résiduelles pour toutes les paires de marchés admissibles, sans sélectionner seulement les onze paires candidates.
- Comparaison intra-province / inter-provinces, séparément pour 2024–2025 (23 variations mensuelles) et janvier–octobre 2026 (10 variations mensuelles).
- Inclusion d'une paire uniquement si elle a au moins 18 observations en découverte ou 8 en holdout.
- Comparaison complémentaire des onze paires candidates, avec corrélations brutes et résiduelles.

### 13.3 Univers complet des paires admissibles

| Produit | Géographie | Paires découverte | Médiane r découverte | Paires holdout | Médiane r holdout |
|---|---|---:|---:|---:|---:|
| Maïs | Inter-provinces | 206 | 0,022 | 206 | -0,066 |
| Maïs | Intra-province | 4 | 0,074 | 4 | 0,742 |
| Mil | Inter-provinces | 270 | 0,052 | 270 | -0,027 |
| Mil | Intra-province | 6 | 0,545 | 6 | 0,658 |
| Sorgho rouge | Inter-provinces | 270 | -0,002 | 270 | 0,007 |
| Sorgho rouge | Intra-province | 6 | 0,418 | 6 | 0,375 |

Les médianes des corrélations absolues intra-province / inter-provinces sont respectivement :
- Maïs : 0,126 / 0,172 en découverte ; 0,742 / 0,608 en holdout.
- Mil : 0,578 / 0,247 en découverte ; 0,658 / 0,312 en holdout.
- Sorgho rouge : 0,546 / 0,370 en découverte ; 0,375 / 0,295 en holdout.

Le signal intra-province semble plus élevé pour le mil et le sorgho rouge, mais il repose sur seulement 6 paires par produit (4 pour le maïs). Les 10 observations du holdout rendent les corrélations individuelles sensibles à quelques variations. Les distributions inter-provinces restent centrées près de zéro en corrélation signée, même si la médiane absolue du maïs en holdout est élevée : cela reflète une dispersion des corrélations positives et négatives, pas un lien positif généralisé.

### 13.4 Géographie des onze paires candidates

| Produit | Paire | Provinces | Type | r résiduel 2024–25 | r résiduel 2026 |
|---|---|---|---|---:|---:|
| Maïs | Bodo–Peni | Logone Oriental–Mandoul | Inter-provinces | 0,928 | 0,749 |
| Maïs | Atrone–Dembe | N'Djamena–N'Djamena | Intra-province | 0,988 | 0,987 |
| Mil | Abeche–Adre | Ouaddai–Ouaddai | Intra-province | 0,886 | 0,574 |
| Mil | Bagasola–Bol | Kanem–Lac | Inter-provinces | 0,955 | 0,898 |
| Mil | Bagasola–Mao | Kanem–Kanem | Intra-province | 0,942 | 0,742 |
| Mil | Bol–Mao | Lac–Kanem | Inter-provinces | 0,929 | 0,957 |
| Mil | Atrone–Dembe | N'Djamena–N'Djamena | Intra-province | 0,981 | 0,999 |
| Sorgho rouge | Bodo–Moundou | Logone Oriental–Logone Oriental | Intra-province | 0,820 | 0,566 |
| Sorgho rouge | Kelo–Moundou | Tandjile–Logone Oriental | Inter-provinces | 0,877 | 0,607 |
| Sorgho rouge | Mao–Moussoro | Kanem–Barh el Gazel | Inter-provinces | 0,976 | 1,000 |
| Sorgho rouge | Atrone–Dembe | N'Djamena–N'Djamena | Intra-province | 0,916 | 0,988 |

Les onze paires conservent des corrélations résiduelles positives, mais elles ont été sélectionnées dans l'analyse précédente : cette table ne constitue donc pas une comparaison indépendante des groupes géographiques.

### 13.5 Interprétation et décision

1. Les résultats suggèrent une association plus forte entre certains marchés d'une même province, surtout pour le mil et le sorgho rouge.
2. Le nombre de paires intra-province est trop faible pour conclure à un effet géographique général.
3. Les paires inter-provinces Bagasola–Bol, Bol–Mao et Mao–Moussoro restent fortement corrélées ; une frontière provinciale n'empêche donc pas un co-mouvement.
4. Les paires Atrone–Dembe sont intra-urbaines dans N'Djamena et ne démontrent pas un mécanisme de transmission entre provinces.
5. La province n'est qu'un proxy grossier. Sans coordonnées vérifiées des marchés, aucune conclusion sur la distance ou l'accessibilité logistique n'est autorisée.

**Décision :** GO pour poursuivre l'analyse géographique descriptive, avec prudence. NO-GO pour une variable de distance, un réseau logistique, une hiérarchie de marchés ou une fonctionnalité de transmission. La prochaine étape utile est de vérifier indépendamment les localisations exactes des marchés et d'obtenir une fenêtre temporelle supplémentaire pour le holdout.

Toutes les requêtes Supabase ont été en lecture seule. Aucun enregistrement, schéma, modèle, endpoint, scheduler ou service de production n'a été modifié.


### 14. Persistance descriptive des écarts relatifs de prix FEWS NET

Cette analyse prolonge les tests de co-mouvement en étudiant directement le rapport de prix entre deux marchés d'un même produit. Elle utilise uniquement `public.v_clean_markets`, source FEWS NET, unité XAF/kg, prix positifs, pour le maïs (`Maize (Corn)`), le mil (`Millet`) et le sorgho rouge (`Sorghum (red)`). Les observations sont agrégées analytiquement au niveau marché-produit-mois ; aucune ligne source n'est modifiée.

Pour chaque paire, l'écart relatif est défini par :

`s(t) = ln(prix_marche_A(t) / prix_marche_B(t))`

Les paires sont retenues lorsqu'elles disposent d'au moins 18 variations mensuelles consécutives dans la fenêtre de découverte 2024–2025 et d'au moins 8 dans la fenêtre de validation temporelle janvier–octobre 2026. Contrairement à l'analyse des corrélations corrigées, ce calcul de rapport de prix ne requiert pas de marché témoin : un facteur multiplicatif commun au produit s'annule dans le rapport, mais les différences de qualité, de collecte, de saisonnalité locale et les ruptures de série ne disparaissent pas automatiquement.

#### 14.1 Couverture et stabilité du rapport de prix

| Produit | Géographie | Paires admissibles | Décalage médian absolu de la moyenne du log-rapport entre fenêtres | Écart-type médian du log-rapport en 2026 |
|---|---|---:|---:|---:|
| Maïs | Inter-provinces | 206 | 0,1460 | 0,1172 |
| Maïs | Intra-province | 4 | 0,0929 | 0,0667 |
| Mil | Inter-provinces | 270 | 0,0541 | 0,1249 |
| Mil | Intra-province | 6 | 0,0211 | 0,0640 |
| Sorgho rouge | Inter-provinces | 270 | 0,1089 | 0,1619 |
| Sorgho rouge | Intra-province | 6 | 0,0871 | 0,1214 |

Les décalages médians du log-rapport montrent que les niveaux relatifs ne sont pas uniformément stables. Le maïs inter-provinces et le sorgho rouge inter-provinces présentent des déplacements plus importants que le mil inter-provinces dans cet échantillon. Les groupes intra-province sont très petits (4 à 6 paires) et ne permettent pas une conclusion générale sur l'effet de la proximité géographique.

#### 14.2 Diagnostic exploratoire de correction de l'écart

Pour chaque paire et chaque fenêtre, une régression descriptive a été calculée :

`Δs(t) = α + β × s(t−1) + ε(t)`

Le coefficient β mesure l'association entre l'écart relatif du mois précédent et sa variation au mois suivant. Il ne constitue pas, à lui seul, un test de cointégration ou de stationnarité. La régression n'inclut pas de retards supplémentaires, de correction HAC, d'effets saisonniers ni de correction pour les nombreuses paires testées.

| Produit | Géographie | β négatif dans les deux fenêtres | β compris entre −1 et 0 dans les deux fenêtres | Paires admissibles |
|---|---|---:|---:|---:|
| Maïs | Inter-provinces | 206 | 85 | 206 |
| Maïs | Intra-province | 4 | 1 | 4 |
| Mil | Inter-provinces | 251 | 192 | 270 |
| Mil | Intra-province | 6 | 5 | 6 |
| Sorgho rouge | Inter-provinces | 241 | 171 | 270 |
| Sorgho rouge | Intra-province | 6 | 5 | 6 |

Le signe négatif de β est fréquent dans les deux fenêtres, mais le coefficient médian du maïs inter-provinces passe de −0,371 en découverte à −1,080 en validation ; le mil passe de −0,570 à −0,534 et le sorgho rouge de −0,620 à −0,677. Un β inférieur à −1 correspond à une correction avec dépassement dans cette régression simplifiée, pas à une convergence économique démontrée. La fréquence élevée des signes négatifs doit être vérifiée avec des tests de racine unitaire/cointégration adaptés, des erreurs tenant compte de l'autocorrélation et une correction des comparaisons multiples. Les fenêtres courtes, notamment les 10 variations maximum en 2026, rendent les coefficients instables.

#### 14.3 Exemples de rapports annuels parmi les onze paires candidates

| Produit | Paire A/B | Moyenne ln(A/B), 2024 | 2025 | 2026 |
|---|---|---:|---:|---:|
| Maïs | Bodo / Peni | −0,1349 | −0,0325 | −0,0100 |
| Maïs | Atrone / Dembe | 0,0028 | −0,0125 | −0,0073 |
| Mil | Abeche / Adre | −0,1448 | −0,2099 | −0,1962 |
| Mil | Bagasola / Bol | −0,0365 | −0,0215 | −0,0253 |
| Mil | Bagasola / Mao | −0,1138 | −0,1502 | −0,1300 |
| Mil | Bol / Mao | −0,0773 | −0,1287 | −0,1047 |
| Mil | Atrone / Dembe | 0,0029 | −0,0233 | −0,0321 |
| Sorgho rouge | Bodo / Moundou | −0,2392 | −0,2872 | −0,2817 |
| Sorgho rouge | Kelo / Moundou | 0,0333 | 0,0733 | 0,1843 |
| Sorgho rouge | Mao / Moussoro | 0,0433 | 0,0533 | 0,0499 |
| Sorgho rouge | Atrone / Dembe | −0,0087 | 0,0019 | 0,0286 |

Les rapports Bagasola/Bol (mil) et Mao/Moussoro (sorgho rouge) sont relativement stables sur les trois années dans les valeurs publiées. À l'inverse, Kelo/Moundou (sorgho rouge) présente un déplacement progressif du rapport, tandis que Bodo/Peni (maïs) se rapproche de zéro entre 2024 et 2026. Ces évolutions sont descriptives : elles ne démontrent ni arbitrage, ni convergence causale, ni flux commerciaux.

Pour Mao/Moussoro, l'écart-type du log-rapport en 2026 est particulièrement faible (0,0019), alors que les deux prix évoluent fortement. Les 20 observations FEWS NET consultées sur 2026 portent toutes un score qualité de 1 et aucun drapeau OUTLIER. Les audits de provenance antérieurs retrouvaient également les 612 observations brutes/publicées des 18 séries candidates avec une correspondance unique. Cela confirme l'alignement des valeurs publiées avec les payloads bruts audités, mais ne prouve pas que les deux séries ont été collectées indépendamment. Ce rapport très stable doit donc rester un point de contrôle de provenance, pas être présenté comme preuve de transmission.

#### 14.4 Décision

- **GO recherche descriptive** : les rapports de prix révèlent des écarts persistants pour certaines paires et des déplacements notables pour d'autres. Cette piste mérite des tests plus robustes.
- **NO-GO inférence de cointégration / arbitrage / transmission** : aucune conclusion de stationnarité, de vitesse d'ajustement économique, de marché leader ou de possibilité d'achat-revente ne peut être tirée de ces régressions simples.
- **NO-GO produit** : ne pas ajouter d'alertes d'arbitrage, de réseau de transmission ou de recommandations de transport dans FreeData.AI sur cette base.

La suite scientifique recommandée est de préspécifier des tests de stationnarité/cointégration sur l'univers complet des paires, d'estimer l'incertitude avec une méthode adaptée à l'autocorrélation et aux petits échantillons, d'appliquer une correction des comparaisons multiples et de réserver une période future non utilisée pour la sélection. Il faut aussi continuer à vérifier l'indépendance de collecte des séries presque parallèles. Les données disponibles s'arrêtent à octobre 2026 ; une validation temporelle plus convaincante nécessite de nouvelles observations.
