# FreeData.AI — Deployment, Operations & Recovery

## Environment Variables
| Variable | Purpose | Required |
| :--- | :--- | :--- |
| `SUPABASE_URL` | Supabase project URL | Yes (prod) |
| `SUPABASE_KEY` / `SUPABASE_SERVICE_ROLE_KEY` | Read / privileged server key | Yes (prod) |
| `PREMIUM_API_KEYS` | Comma-separated PRO keys | Yes (PRO) |
| `ADMIN_TOKEN` | Token for `/api/v1/refresh` & `/api/v1/metrics` | Recommended |
| `LLM_API_KEY`, `LLM_BASE_URL`, `LLM_CHAT_MODEL` | LLM synthesis (OpenAI-compatible) | Optional |
| `FREEDATA_PROJECT_DB_PATH` | SQLite path (default `data/freedata_projects.db`) | Optional |
| `FREEDATA_ARTIFACTS_DIR` | PDF artifacts path (default `data/artifacts`) | Optional |
| `CORS_ORIGINS` | Allowed frontend origins | Yes (prod) |

## Database Migrations
Apply SQL scripts in order in Supabase SQL Editor:
`sql/01_silver_v_clean_markets.sql` → ... → `sql/09_lock_premium_tables_rls.sql` → `sql/10_projects_and_study_versions.sql` → `sql/11_subscriptions_and_usage_metering.sql` → `sql/12_admin_rbac_and_audit.sql` → `sql/13_app_private_schema.sql` → `sql/16_public_rag.sql` et `sql/19_public_rag_lexical_fallback.sql`.

Le RAG public dispose de deux sources complémentaires. Le **moteur local hybride** charge au démarrage les fichiers Markdown/TXT activés dans `docs/manifest.json` et dont `redistribution_ok=true` ; il combine BM25 et similarité déterministe, sans appel à Jina ni écriture Supabase. Il sert de fallback lorsque le corpus Supabase est vide ou indisponible. Le corpus actuellement approuvé comprend les trois guides originaux de `docs/knowledge/`; le bulletin WFP/PAM est désactivé et non redistribuable tant que sa licence n'est pas vérifiée.

Le stockage documentaire Supabase utilise `public.rag_documents`, `public.rag_chunks` et la RPC vectorielle `match_chunks`. La migration `sql/16_public_rag.sql` installe pgvector (1024 dimensions pour Jina v3), limite la lecture publique aux documents explicitement autorisés à la redistribution et réserve l'écriture au rôle `service_role`. La migration `sql/19_public_rag_lexical_fallback.sql` ajoute la recherche lexicale PostgreSQL (`search_chunks_lexical`) et son index GIN ; elle conserve `SECURITY INVOKER` et les mêmes politiques RLS. Elle est nécessaire uniquement pour activer le fallback lexical **dans Supabase** ; le moteur local fonctionne sans cette migration.

Pour indexer des documents dans Supabase, valider d'abord `docs/manifest.json` avec `python scripts/build_vector_store.py --dry-run`, puis utiliser `python scripts/build_vector_store.py` uniquement depuis un environnement disposant de `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY` et `EMBED_API_KEY`, après confirmation du quota/coût embeddings. L'indexation réelle écrit dans Supabase et appelle le fournisseur d'embeddings. Une entrée `enabled: false` est révoquée de la recherche publique et ses anciens extraits supprimés lors de l'indexation. Les documents externes ne doivent être activés qu'après vérification de leurs droits de redistribution.

## Environments & CI/CD Workflow
- **Development**: Local `.venv` + `uvicorn api.server:app --reload`, `ALLOW_LOCALHOST_CORS=1`, `REQUIRE_SIGNED_USER_AUTH=0`.
- **Staging**: Render preview/staging branch + Firebase Hosting preview channel (`firebase hosting:channel:deploy staging`), running full `pytest` + `flutter test` before promotion.
- **Production**: Render Web Service ([render.yaml](render.yaml)) + Firebase Hosting (`build/web`), `ALLOW_LOCALHOST_CORS=0`, `ENABLE_DOCS=0`, `REQUIRE_SIGNED_USER_AUTH=1`.

## Backup & Disaster Recovery (RPO / RTO)
- **RPO**: <= 24 hours (daily automated SQLite hot backup via `POST /api/v1/admin/backup` / `src/backup.py` + Supabase daily PITR/snapshots).
- **RTO**: <= 30 minutes (restore latest verified `.db` backup + `PRAGMA integrity_check`, redeploy Render commit, verify `GET /api/v1/health`).
- **Retention**: 30 daily backups, 12 monthly snapshots. Restoration must be verified with `verify_sqlite_integrity()`.

## Cost & Infrastructure Scenarios (Planning Estimates)
1. **Low-cost initial deployment** (Free/Starter): Render Starter + Supabase Free + Firebase Hosting Spark + Groq/open LLM API (~$0–$25/month).
2. **Growing user base** (1,000+ MAU): Render Standard + persistent disk for SQLite/artifacts + Supabase Pro + Upstash Redis for shared rate limits (~$45–$100/month + LLM token usage).
3. **Larger production environment** (10,000+ MAU): Multi-worker Render/container autoscaling + Supabase PostgreSQL for `sql/10`–`12` + dedicated background worker for PDF/ML jobs (~$150+/month + LLM token usage).

## Deployment Commands
```powershell
# Backend (Render auto-deploys on push to main)
git push origin main

# Frontend (Firebase Hosting)
cd frontend_flutter
flutter analyze --no-fatal-infos
flutter test
flutter build web --release --dart-define=API_BASE_URL=https://freedata-ai.onrender.com
firebase deploy --only hosting
```

## Health Checks, Backup & Rollback
- **Health / readiness**: `GET /api/v1/health` renvoie HTTP 200 uniquement lorsque le moteur est chargé (`status == "ok"`), et HTTP 503 avec `status == "degraded"` sinon. Render peut ainsi détecter un démarrage incomplet. Vérifier également `series_count` et `data_freshness`.
- **Metrics**: `GET /api/v1/metrics` (with `X-Admin-Token`: `total_requests`, `error_4xx`, `error_5xx`, `qa_blocked`, `avg_latency_ms`).
- **Backup**: Back up `FREEDATA_PROJECT_DB_PATH` (SQLite `.backup` or persistent disk snapshot) and `FREEDATA_ARTIFACTS_DIR` daily.
- **Rollback**: Redeploy previous Render commit (`git revert` + `git push origin main`) and `firebase hosting:rollback` if needed.



## Persistance PostgreSQL (Supabase) — recommandé en production

Le disque de Render (offre gratuite) est éphémère : sans base externe, projets, abonnements, tickets, journaux admin
et PDF d'études sont perdus à chaque redéploiement/redémarrage.

1. Supabase > **Connect** > **Session pooler** : copier l'URL (Render n'a pas d'IPv6, la connexion directe échoue).
2. Render > Environment : `SUPABASE_DB_URL=<URL>` (déjà utilisée pour lire les tables Gold ; le même rôle sert ici).
3. Redéployer. Au démarrage l'API crée le schéma privé `freedata_app` (RLS activée, aucun droit pour `anon`/`authenticated`,
   schéma non exposé par l'API REST). Voir `sql/13_app_private_schema.sql` pour les vérifications.
4. Les PDF d'études sont stockés en base (`study_artifacts`) ; plus besoin de `FREEDATA_ARTIFACTS_DIR` persistant.

Sans `SUPABASE_DB_URL`, le comportement SQLite reste inchangé (développement local, tests). Les données SQLite existantes
ne sont pas migrées automatiquement (sur Render elles n'existent plus après redéploiement). `POST /api/v1/admin/backup`
ne sauvegarde que les fichiers SQLite ; en mode Postgres, utiliser les sauvegardes/PITR de Supabase.
