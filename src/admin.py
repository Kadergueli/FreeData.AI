"""Centralized Admin RBAC, User Management, Model Flags, and Immutable Audit Logging."""
from __future__ import annotations

import os
import sqlite3

from src import db as _db
import uuid
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Optional
import logging

logger = logging.getLogger(__name__)

ROLE_PERMISSIONS: dict[str, set[str]] = {
    "read_only_analyst": {"read_overview"},
    "support_admin": {"read_overview", "manage_users", "manage_subscriptions"},
    "platform_admin": {
        "read_overview",
        "manage_users",
        "manage_subscriptions",
        "manage_models",
        "manage_data_governance",
        "manage_system",
    },
    "super_admin": {
        "read_overview",
        "manage_users",
        "manage_roles",
        "manage_subscriptions",
        "manage_models",
        "manage_data_governance",
        "manage_system",
        "delete_user_data",
    },
}


def _utc_now() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


class AdminService:
    """SQLite-backed RBAC, account suspension, model availability flags, and admin audit logs."""

    def __init__(self, db_path: Optional[str] = None, *, database_url: Optional[str] = None, schema: Optional[str] = None) -> None:
        self._pg_url = _db.resolve_backend(db_path, database_url_override=database_url)
        self._pg_schema = _db.validate_schema(schema) if schema else (_db.new_test_schema(db_path) if (self._pg_url and db_path) else _db.DEFAULT_SCHEMA)
        self.db_path = Path(db_path or os.getenv("FREEDATA_ADMIN_DB_PATH", "data/freedata_admin.db"))
        if not self._pg_url:
            self.db_path.parent.mkdir(parents=True, exist_ok=True)
        self._init_schema()

    def _connect(self):
        if self._pg_url:
            return _db.pg_connect(self._pg_url, self._pg_schema)
        conn = sqlite3.connect(str(self.db_path), timeout=15.0)
        conn.row_factory = sqlite3.Row
        conn.execute("PRAGMA journal_mode = WAL;")
        return conn

    def _init_schema(self) -> None:
        with self._connect() as conn:
            conn.executescript(
                """
                CREATE TABLE IF NOT EXISTS admin_accounts (
                    user_id TEXT PRIMARY KEY,
                    role TEXT NOT NULL DEFAULT 'user',
                    account_status TEXT NOT NULL DEFAULT 'active',
                    updated_at TEXT NOT NULL
                );
                CREATE TABLE IF NOT EXISTS model_flags (
                    profile_id TEXT PRIMARY KEY,
                    enabled INTEGER NOT NULL DEFAULT 1,
                    updated_by TEXT NOT NULL,
                    updated_at TEXT NOT NULL
                );
                CREATE TABLE IF NOT EXISTS admin_audit_logs (
                    audit_id TEXT PRIMARY KEY,
                    actor TEXT NOT NULL,
                    actor_role TEXT NOT NULL,
                    action TEXT NOT NULL,
                    resource_type TEXT NOT NULL,
                    resource_id TEXT NOT NULL,
                    details TEXT NOT NULL DEFAULT '',
                    created_at TEXT NOT NULL
                );
                """
            )
            if self._pg_url:
                _db.harden_tables(conn)

    @staticmethod
    def check_permission(role: str, permission: str) -> None:
        perms = ROLE_PERMISSIONS.get(role)
        if not perms or permission not in perms:
            raise PermissionError(f"Rôle '{role}' non autorisé pour l'action '{permission}'.")

    def log_action(
        self,
        *,
        actor: str,
        actor_role: str,
        action: str,
        resource_type: str,
        resource_id: str,
        details: str = "",
    ) -> dict[str, Any]:
        rec = {
            "audit_id": f"ADM-{uuid.uuid4().hex[:10].upper()}",
            "actor": actor,
            "actor_role": actor_role,
            "action": action,
            "resource_type": resource_type,
            "resource_id": resource_id,
            "details": details,
            "created_at": _utc_now(),
        }
        with self._connect() as conn:
            conn.execute(
                """
                INSERT INTO admin_audit_logs (audit_id, actor, actor_role, action, resource_type, resource_id, details, created_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    rec["audit_id"], rec["actor"], rec["actor_role"], rec["action"],
                    rec["resource_type"], rec["resource_id"], rec["details"], rec["created_at"],
                ),
            )
        return rec

    def set_user_status(
        self,
        *,
        actor: str,
        actor_role: str,
        target_user_id: str,
        status: str,
        reason: str = "",
    ) -> dict[str, Any]:
        self.check_permission(actor_role, "manage_users")
        if status not in ("active", "suspended"):
            raise ValueError("Statut invalide (active | suspended).")
        now = _utc_now()
        with self._connect() as conn:
            conn.execute(
                """
                INSERT INTO admin_accounts (user_id, role, account_status, updated_at)
                VALUES (?, 'user', ?, ?)
                ON CONFLICT (user_id) DO UPDATE SET account_status = excluded.account_status, updated_at = excluded.updated_at
                """,
                (target_user_id, status, now),
            )
        self.log_action(
            actor=actor,
            actor_role=actor_role,
            action=f"set_user_status:{status}",
            resource_type="user",
            resource_id=target_user_id,
            details=reason,
        )
        return {"user_id": target_user_id, "account_status": status, "updated_at": now}

    # Du moins au plus privilégié ; « user » = accès administrateur révoqué.
    ROLE_RANK = {"user": 0, "read_only_analyst": 1, "support_admin": 2, "platform_admin": 3, "super_admin": 4}

    def assigned_role(self, actor: str) -> Optional[str]:
        """Rôle enregistré par un super_admin pour cet acteur (None s'il n'y en a pas)."""
        with self._connect() as conn:
            row = conn.execute("SELECT role FROM admin_accounts WHERE user_id = ?", (actor,)).fetchone()
        return str(row["role"]) if row and row["role"] else None

    def effective_role(self, actor: str, token_role: str) -> str:
        """Rôle effectif = le plus restrictif entre celui du jeton et celui enregistré en base.

        La base ne peut que RESTREINDRE (jamais élever) : un jeton divulgué se neutralise sans redéployer
        en assignant « user » (révocation) ou un rôle plus faible à son acteur.
        """
        assigned = self.assigned_role(actor)
        if assigned is None or assigned not in self.ROLE_RANK:
            return token_role
        if self.ROLE_RANK[assigned] < self.ROLE_RANK.get(token_role, 0):
            return assigned
        return token_role

    def assign_role(
        self,
        *,
        actor: str,
        actor_role: str,
        target_user_id: str,
        new_role: str,
        reason: str = "",
    ) -> dict[str, Any]:
        self.check_permission(actor_role, "manage_roles")
        if new_role not in (*ROLE_PERMISSIONS.keys(), "user"):
            raise ValueError(f"Rôle invalide : {new_role}")
        if target_user_id == actor:
            raise ValueError("Vous ne pouvez pas modifier votre propre rôle (risque de verrouillage).")
        now = _utc_now()
        with self._connect() as conn:
            conn.execute(
                """
                INSERT INTO admin_accounts (user_id, role, account_status, updated_at)
                VALUES (?, ?, 'active', ?)
                ON CONFLICT (user_id) DO UPDATE SET role = excluded.role, updated_at = excluded.updated_at
                """,
                (target_user_id, new_role, now),
            )
        self.log_action(
            actor=actor,
            actor_role=actor_role,
            action="assign_role",
            resource_type="user",
            resource_id=target_user_id,
            details=f"role={new_role}; {reason}",
        )
        return {"user_id": target_user_id, "role": new_role, "updated_at": now}

    def is_user_suspended(self, user_id: str) -> bool:
        """Retourne True si l'identifiant (avec ou sans préfixe user:) est suspendu dans admin_accounts."""
        clean = (user_id or "").strip()
        if not clean:
            return False
        raw = clean.removeprefix("user:")
        candidates = tuple({clean, raw, f"user:{raw}"})
        placeholders = ",".join("?" for _ in candidates)
        with self._connect() as conn:
            row = conn.execute(
                f"SELECT account_status FROM admin_accounts WHERE user_id IN ({placeholders}) AND account_status = 'suspended' LIMIT 1",
                candidates,
            ).fetchone()
        return row is not None

    def list_users(
        self,
        sub_store: Any,
        *,
        auth_store: Any = None,
        q: Optional[str] = None,
        status: Optional[str] = None,
        limit: int = 50,
        offset: int = 0,
    ) -> list[dict[str, Any]]:
        """Lists users with role, status, email, subscription, and usage count (never private conversations/files)."""
        with self._connect() as conn:
            acc_rows = {r["user_id"]: dict(r) for r in conn.execute("SELECT * FROM admin_accounts").fetchall()}

        with sub_store._connect() as sconn:
            sub_rows = {r["user_id"]: dict(r) for r in sconn.execute("SELECT user_id, plan_id, status FROM subscriptions").fetchall()}
            ev_counts = {
                r["user_id"]: int(r["cnt"])
                for r in sconn.execute("SELECT user_id, COUNT(*) AS cnt FROM usage_events GROUP BY user_id").fetchall()
            }

        auth_by_owner: dict[str, dict[str, Any]] = {}
        if auth_store is not None and hasattr(auth_store, "list_accounts"):
            try:
                for u in auth_store.list_accounts():
                    raw_id = str(u.get("user_id") or "").strip().removeprefix("user:")
                    if raw_id:
                        auth_by_owner[f"user:{raw_id}"] = u
                        auth_by_owner[raw_id] = u
            except Exception:
                logger.warning("Erreur ignorée (src/admin.py) ", exc_info=True)

        raw_ids = set(acc_rows.keys()) | set(sub_rows.keys()) | set(ev_counts.keys())
        for u in auth_by_owner.values():
            raw_id = str(u.get("user_id") or "").strip().removeprefix("user:")
            if raw_id and raw_id not in raw_ids and f"user:{raw_id}" not in raw_ids:
                raw_ids.add(f"user:{raw_id}")

        all_ids = sorted(raw_ids)
        out: list[dict[str, Any]] = []
        q_low = (q or "").strip().lower()
        for uid in all_ids:
            bare = uid.removeprefix("user:")
            pref = f"user:{bare}"
            acc = acc_rows.get(uid) or acc_rows.get(pref) or acc_rows.get(bare) or {}
            sub = sub_rows.get(uid) or sub_rows.get(pref) or sub_rows.get(bare) or {}
            auth_u = auth_by_owner.get(uid) or auth_by_owner.get(pref) or auth_by_owner.get(bare) or {}
            acc_status = acc.get("account_status") or auth_u.get("status") or "active"
            email = str(auth_u.get("email") or "")
            display_name = str(auth_u.get("display_name") or "")
            searchable = f"{uid} {email} {display_name}".lower()
            if q_low and q_low not in searchable:
                continue
            if status and acc_status != status:
                continue
            out.append({
                "user_id": uid,
                "email": email,
                "display_name": display_name,
                "role": acc.get("role", "user"),
                "account_status": acc_status,
                "status": acc_status,
                "plan_id": sub.get("plan_id", "free"),
                "subscription_status": sub.get("status", "active"),
                "usage_events_count": ev_counts.get(uid, 0) or ev_counts.get(pref, 0) or ev_counts.get(bare, 0),
            })
        return out[offset : offset + limit]

    def set_model_enabled(
        self,
        *,
        actor: str,
        actor_role: str,
        profile_id: str,
        enabled: bool,
        reason: str = "",
    ) -> dict[str, Any]:
        self.check_permission(actor_role, "manage_models")
        now = _utc_now()
        with self._connect() as conn:
            conn.execute(
                """
                INSERT INTO model_flags (profile_id, enabled, updated_by, updated_at)
                VALUES (?, ?, ?, ?)
                ON CONFLICT (profile_id) DO UPDATE SET enabled = excluded.enabled, updated_by = excluded.updated_by, updated_at = excluded.updated_at
                """,
                (profile_id, 1 if enabled else 0, actor, now),
            )
        self.log_action(
            actor=actor,
            actor_role=actor_role,
            action=f"set_model_enabled:{enabled}",
            resource_type="model_profile",
            resource_id=profile_id,
            details=reason,
        )
        return {"profile_id": profile_id, "enabled": enabled, "updated_at": now}

    def list_model_flags(self) -> dict[str, bool]:
        with self._connect() as conn:
            rows = conn.execute("SELECT profile_id, enabled FROM model_flags").fetchall()
            return {r["profile_id"]: bool(r["enabled"]) for r in rows}

    def list_audit_logs(self, limit: int = 50) -> list[dict[str, Any]]:
        with self._connect() as conn:
            rows = conn.execute("SELECT * FROM admin_audit_logs ORDER BY created_at DESC LIMIT ?", (limit,)).fetchall()
            return [dict(r) for r in rows]

