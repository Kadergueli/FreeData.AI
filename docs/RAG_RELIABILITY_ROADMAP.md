# RAG Reliability & AI Shortcuts — chantier prioritaire

**Statut :** Phase 0 — audit de référence et critères d'acceptation
**Branche :** feature/rag-reliability-and-ai-shortcuts-2026-12
**Périmètre :** RAG public, documents privés, assistant conversationnel et raccourcis IA des modules métier.

## 1. Objectif produit

FreeData.AI doit fournir des réponses explicables et traçables, sans confondre : connaissances documentaires (RAG), données observées, prévisions ML, valeurs/hypothèses saisies, résultats des moteurs déterministes et interprétations du LLM.

Le RAG explique et documente. Il ne recalcule jamais un simulateur, ne remplace pas les données métier et ne transforme pas une hypothèse en fait.

## 2. Cartographie de l'existant (main audité)

### Recherche documentaire
- RAG public : MarketDataProvider.retrieve_rag_chunks() dans src/ai_agent.py, embeddings Jina v3 (1024 dimensions), RPC Supabase match_chunks, seuil par défaut 0.68.
- RAG privé : UserDocumentStore.retrieve_for_owner() dans src/user_documents.py, recherche hybride BM25 + similarité Jina ou fallback local, filtrée par propriétaire/projet.
- Moteur hybride expérimental : src/rag_engine.py, utilisé pour recherche/benchmarks distincts.
- Synthèse : FreeDataAIAgent.answer() et _synthesize_with_llm(); orchestration HTTP et transmission des documents privés dans api/server.py.

### Raccourcis et flux IA déjà présents
- Chat : raccourcis préconfigurés prévision Mil, Credit Passport, alertes, tendance Sorgho et saisonnalité/stockage dans frontend_flutter/lib/screens/chat_screen.dart.
- Prévisions : « Analyser / Business Plan (IA) » dans forecast_screen.dart.
- Arbitrage interprovincial : « Expliquer avec l’IA » et génération de business plan dans market_pro_screen.dart.
- Plan de campagne : « Expliquer avec l’IA » et création de business plan dans campaign_plan_screen.dart.
- Compte d’exploitation agricole : « Expliquer avec l’IA » et création de business plan/dossier de financement dans farm_operating_account_screen.dart.
- Les écrans transmettent leurs prompts au chat via onAskAssistant/onSelectPrompt. Ces raccourcis sont des contrats fonctionnels : contexte, chiffres, hypothèses et limites affichés doivent survivre au passage dans le chat.

## 3. Risques prioritaires

1. Défaillance silencieuse du retrieval public : retrieve_rag_chunks() retourne une liste vide si Jina/Supabase est absent ou en erreur. Distinguer absence de source pertinente et service indisponible; prévoir un fallback lexical testé.
2. Défaillance silencieuse du retrieval privé : api/server.py intercepte les exceptions de récupération et continue avec une liste vide. Le chat doit distinguer aucun document pertinent et recherche indisponible, sans divulguer les détails techniques.
3. Pipelines parallèles : retriever public, coffre privé et HybridRAGEngine ne doivent pas être fusionnés à l’aveugle. Un contrat commun de résultat peut unifier observabilité/ranking tout en conservant ACL et politiques de source.
4. Raccourcis métier : prompts d’explication avec contexte visible complet et invariance des chiffres. Les prompts de business plan doivent utiliser le moteur déterministe et demander les données financières manquantes.
5. Mauvais routage : « explique le business plan » doit rester une demande d’explication, pas une demande de création. Création et explication sont deux intents distincts.
6. Provenance : chaque extrait doit transporter source, éditeur, page, URL, type de corpus, statut d’indexation et score. Les citations doivent correspondre aux passages réellement fournis au générateur.
7. Sécurité : les instructions présentes dans les documents sont des données non fiables, jamais des consignes système. Le RAG privé reste isolé par utilisateur et projet.

## 4. Contrat de réponse documentaire

Chaque réponse RAG doit fournir une réponse liée à la question, des citations uniquement si elles existent, une distinction entre fait sourcé/interprétation/limite et une abstention ciblée si les preuves manquent.

États internes attendus : ok, no_relevant_evidence, retrieval_degraded, retrieval_unavailable, private_scope_denied. Ne jamais fabriquer titre, éditeur, page, URL, score, date ou couverture.

## 5. Contrat des raccourcis IA

### Expliquer avec l’IA
Transmettre un contexte structuré : module, valeurs saisies et unités, résultats calculés, version du calculateur si disponible, observations historiques et périmètre géographique, prévisions/horizon/intervalle, hypothèses par défaut étiquetées, champs indisponibles et limites.

Le LLM explique mais ne remplace pas les résultats. Une contradiction entre contexte structuré et texte libre doit être signalée, jamais arbitrée en choisissant un chiffre.

### Préparer un business plan
1. Identifier l’activité : production agricole, négoce, transformation ou autre.
2. Sélectionner le moteur déterministe compatible.
3. Utiliser les résultats calculés comme source d’autorité financière.
4. Demander les données obligatoires manquantes avant projection.
5. Étiqueter les valeurs : saisie, défaut, observation, prévision ou calcul.
6. Ne jamais assimiler demande de prêt et accord de prêt.
7. Ne pas calculer le DSCR sans échéancier et modalités de remboursement.
8. Contrôler la cohérence du dossier avant PDF.

Le moteur de business plan de négoce ne doit pas être présenté comme un moteur complet de production à la ferme.

## 6. Plan de réalisation

### Phase 0 — Référence et benchmark (ce commit)
- Documenter l’architecture et les contrats attendus.
- Ajouter des cas FR/EN couvrant retrieval, réponses, citations, raccourcis, chiffres et sécurité.

### Phase 1 — Diagnostic observable
- Résultat de retrieval typé avec statut, timings et diagnostics non sensibles.
- Distinguer absence de documents, absence de pertinence, indexation partielle et indisponibilité fournisseur.
- Tests unitaires Jina, Supabase et fallback lexical.

### Phase 2 — Retrieval robuste
- Contrat commun de preuve public/privé.
- Fusion BM25 + dense; comparer RRF sans l’adopter sans benchmark.
- Filtres d’accès avant toute fusion/reranking.
- Tests de non-fuite inter-utilisateurs et inter-projets.

### Phase 3 — Raccourcis et génération contrôlée
- Payload structuré versionné depuis les écrans métier.
- Séparation stricte entre explain, create_business_plan et document_qa.
- Garde-fou d’invariance des chiffres et validation de provenance.
- Tests de bout en bout prévision, arbitrage, campagne et exploitation.

### Phase 4 — Évaluation et release gate
- Recall@k, MRR@k et précision contextuelle si labels disponibles.
- Faithfulness, correction, pertinence, qualité des citations, abstention, latence et coût.
- Évaluation humaine sur un échantillon métier; juge LLM facultatif, jamais arbitre unique.
- Aucun déploiement avant tests verts et revue des écarts.

## 7. Release gate minimal

- Aucun chiffre du simulateur modifié dans une explication IA.
- Aucun prêt demandé présenté comme accordé.
- Aucune citation sans preuve récupérée.
- Aucun contenu privé hors du propriétaire/projet autorisé.
- Une panne de retrieval n’est jamais présentée comme absence d’information dans le corpus.
- Un document sans réponse pertinente déclenche une abstention claire.
- Chaque benchmark enregistre commit, modèle, prompt, paramètres d’indexation/retrieval, top-k, latence et résultats.

## 8. Hors périmètre immédiat

- Pas de changement de fournisseur LLM ou embeddings sans mesure comparative.
- Pas de réindexation massive ni suppression de documents.
- Pas de changement de seuil de similarité en production sans benchmark.
- Pas de modification du calculateur financier dans ce chantier RAG; les écarts financiers sont un contrat d’intégration IA/métier à reproduire en test.