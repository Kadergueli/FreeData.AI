import os
from dataclasses import dataclass

try:
    from dotenv import load_dotenv
    load_dotenv()
except ImportError:
    pass


ON_RENDER = bool(os.getenv("RENDER", "").strip())   # Render définit RENDER=true dans chaque service


def _parse_trusted_proxy_hops(raw: str) -> int | None:
    """Valide TRUSTED_PROXY_HOPS : entier >= 0, sinon None (mode sécurisé par défaut).

    Vide sur Render : 1 (le proxy de Render est toujours devant l'API). Sans cela, tous les visiteurs partageraient l'IP du
    proxy et donc le même quota. Une valeur trop petite ne permet JAMAIS de falsifier l'IP : au pire les visiteurs se regroupent.
    """
    val = (raw or "").strip()
    if not val:
        return 1 if ON_RENDER else None
    if val.isdigit():
        return int(val)
    return None


@dataclass(frozen=True)
class Settings:
    csv_path: str = os.getenv("FREEDATA_CSV_PATH", "freedatatd-markets-full.csv").strip()
    supabase_url: str = os.getenv("SUPABASE_URL", "").strip()
    # Clé de LECTURE (publique / anon) utilisée par l'API.
    # Accepte le nom standard SUPABASE_ANON_KEY et conserve SUPABASE_KEY par compatibilité.
    supabase_key: str = (os.getenv("SUPABASE_ANON_KEY") or os.getenv("SUPABASE_KEY", "")).strip()
    # Clé d'ÉCRITURE (service_role) : uniquement pour scripts/update_predictions.py.
    supabase_service_key: str = os.getenv("SUPABASE_SERVICE_ROLE_KEY", "").strip()
    supabase_db_url: str = os.getenv("SUPABASE_DB_URL", "").strip()
    # Par défaut : uniquement le site officiel (plus de « * » si la variable est absente). « * » reste possible explicitement.
    allowed_origins: str = os.getenv("ALLOWED_ORIGINS", "https://freedata-ai.web.app,https://freedata-ai.firebaseapp.com").strip()
    # Documentation interactive (/docs, /openapi.json) : active en local, désactivée sur Render sauf ENABLE_DOCS=1.
    enable_docs: bool = os.getenv("ENABLE_DOCS", "0" if ON_RENDER else "1").strip().lower() in ("1", "true", "yes")
    # Identifiant d'espace (X-User-Id) : sur Render, seuls les identifiants aléatoires d'au moins 32 caractères sont acceptés
    # (un « local-user » partagé donnerait à tous les visiteurs les mêmes projets). Local : tout identifiant de 3+ caractères.
    allow_weak_user_id: bool = os.getenv("ALLOW_WEAK_USER_ID", "0" if ON_RENDER else "1").strip().lower() in ("1", "true", "yes")
    # Taille maximale d'une requête (octets) ; au-delà : 413.
    max_body_bytes: int = int(os.getenv("MAX_BODY_BYTES", "65536"))
    ollama_base_url: str = os.getenv("OLLAMA_BASE_URL", "").strip()
    ollama_model: str = os.getenv("OLLAMA_MODEL", "llama3.2").strip()
    llm_api_key: str = os.getenv("LLM_API_KEY", "").strip()
    llm_base_url: str = os.getenv("LLM_BASE_URL", "https://api.groq.com/openai/v1").strip()
    llm_chat_model: str = os.getenv("LLM_CHAT_MODEL", "llama-3.3-70b-versatile").strip()
    embed_api_key: str = os.getenv("EMBED_API_KEY", "").strip()
    embed_base_url: str = os.getenv("EMBED_BASE_URL", "https://api.jina.ai/v1/embeddings").strip()
    embed_model: str = os.getenv("EMBED_MODEL", "jina-embeddings-v3").strip()
    # Jeton exigé (en-tête X-Admin-Token) par POST /api/v1/refresh. Vide = endpoint désactivé.
    admin_token: str = os.getenv("ADMIN_TOKEN", "").strip()
    # Jetons par personne : "acteur:rôle:jeton" séparés par ";" (rôle : read_only_analyst, support_admin,
    # platform_admin, super_admin). Le rôle et l'acteur sont déduits du jeton, jamais des en-têtes.
    admin_tokens: str = os.getenv("ADMIN_TOKENS", "").strip()
    # Clés des clients premium (séparées par des virgules), envoyées dans l'en-tête X-Premium-Key.
    # Vide = offre premium DÉSACTIVÉE (chat : repli sur le niveau gratuit ; études avancées : 503).
    # Jamais ADMIN_TOKEN ni une clé générique : le jeton administrateur ne doit pas circuler côté client.
    premium_api_keys: str = (
        os.getenv("PREMIUM_API_KEYS")
        or os.getenv("PREMIUM_API_KEY")
        or os.getenv("FREEDATA_PREMIUM_KEY")
        or os.getenv("FREEDATA_PREMIUM_KEYS")
        or os.getenv("PREMIUM_KEY")
        or os.getenv("PREMIUM_KEYS")
        or os.getenv("X_PREMIUM_KEY")
        or ""
    ).strip()
    # Une série dont le dernier relevé a plus de N mois de retard sur le relevé le plus
    # récent n'est plus servie par l'API (0 = pas de filtre).
    # Écarte les relevés marqués OUTLIER (is_flagged_outlier) AVANT le modèle : un prix aberrant
    # (jusqu'à 12 482 XAF/kg pour une moyenne de ~900) fausse prévisions et volatilité. 0 = désactivé.
    exclude_flagged_outliers: bool = os.getenv("EXCLUDE_FLAGGED_OUTLIERS", "1").strip().lower() not in ("0", "false", "no")
    # Le LLM (tier premium) choisit l'analyse à lancer parmi une liste fermée ; 0 = règles seules.
    llm_routing: bool = os.getenv("LLM_ROUTING", "1").strip().lower() not in ("0", "false", "no")
    max_staleness_months: int = int(os.getenv("MAX_STALENESS_MONTHS", "3"))
    # Nombre de proxys de confiance devant l'API (Render, Cloudflare...). L'IP du client est alors la N-ième entrée en
    # partant de la DROITE de X-Forwarded-For (la partie gauche est falsifiable). Vide = repli sécurisé sur l'IP directe
    # (peer), jamais sur l'en-tête client. Pour diagnostiquer : GET /api/v1/diag/client-ip avec X-Admin-Token.
    trusted_proxy_hops: int | None = _parse_trusted_proxy_hops(os.getenv("TRUSTED_PROXY_HOPS", ""))
    # Liste CIDR/IP optionnelle des proxys directs autorisés à transmettre X-Forwarded-For (séparés par des virgules).
    trusted_proxy_cidrs: str = os.getenv("TRUSTED_PROXY_CIDRS", "").strip()
    # Backend Redis REST optionnel (multi-instances) pour partager les compteurs de rate-limit.
    rate_limit_redis_rest_url: str = os.getenv("UPSTASH_REDIS_REST_URL", "").strip()
    rate_limit_redis_rest_token: str = os.getenv("UPSTASH_REDIS_REST_TOKEN", "").strip()
    # Plafonds indépendants de l'IP (non falsifiables) : requêtes/minute tous clients confondus, et appels chat simultanés.
    global_rate_limit_per_min: int = int(os.getenv("GLOBAL_RATE_LIMIT_PER_MIN", "600"))
    chat_max_concurrency: int = int(os.getenv("CHAT_MAX_CONCURRENCY", "8"))
    # Autorise les origines http://localhost:* (développement). Désactivé par défaut sur Render.
    allow_localhost_cors: bool = os.getenv("ALLOW_LOCALHOST_CORS", "0" if ON_RENDER else "1").strip().lower() not in ("0", "false", "no")

    @property
    def premium_keys(self) -> tuple:
        normalized = self.premium_api_keys.replace(";", ",")
        return tuple(
            cleaned
            for cleaned in (
                part.strip().strip('"').strip("'").strip()
                for part in normalized.split(",")
            )
            if cleaned
        )

    @property
    def read_key(self) -> str:
        """Clé utilisée pour lire. Repli sur service_role par compatibilité (journalisé au démarrage)."""
        return self.supabase_key or self.supabase_service_key

    @property
    def source_read_key(self) -> str:
        """Clé privilégiée réservée aux lectures serveur des vues internes; jamais exposée au client."""
        return self.supabase_service_key

    @property
    def write_key(self) -> str:
        """Clé utilisée pour écrire les tables Gold (script mensuel)."""
        return self.supabase_service_key or self.supabase_key

    @property
    def read_key_is_privileged(self) -> bool:
        return not self.supabase_key and bool(self.supabase_service_key)

    @property
    def data_backend(self) -> str:
        if self.supabase_url and self.read_key:
            return "supabase_rest"
        if self.supabase_db_url:
            return "supabase"
        return "csv"

    @property
    def cors_origins_list(self) -> list[str]:
        if self.allowed_origins == "*":
            return ["*"]
        return [o.strip() for o in self.allowed_origins.split(",") if o.strip()]


settings = Settings()
