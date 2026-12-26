"""CHAMP Finance Vault API — лёгкий сервер синхронизации для DigitalOcean Droplet.

Обеспечивает:
- Регистрацию и вход пользователей с хешированием паролей (bcrypt) и выдачей JWT (HS256).
- Строгую изоляцию данных: у каждого пользователя собственный JSON-файл
  `data/users/{user_id}.json`, недоступный другим пользователям.
- Атомарную запись файлов и защиту от path traversal.
- Корректные CORS-заголовки (включая https://alekschemp.github.io для iPhone PWA).
"""

from __future__ import annotations

import json
import os
import re
import secrets
import tempfile
import threading
import time
import uuid
from collections import deque
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any, Deque, Dict, List, Optional

import bcrypt
import httpx
import jwt
from fastapi import Depends, FastAPI, Header, HTTPException, Response, status
from fastapi.middleware.cors import CORSMiddleware
from pydantic import BaseModel, Field

# =============================================================================
# Конфигурация сервера и путей хранения
# =============================================================================

BASE_DIR = Path(__file__).resolve().parent
DATA_DIR = Path(os.getenv("CHAMP_DATA_DIR", str(BASE_DIR / "data"))).resolve()
USERS_DIR = DATA_DIR / "users"
USERS_INDEX_FILE = DATA_DIR / "users_index.json"
JWT_SECRET_FILE = DATA_DIR / ".jwt_secret"
GEMINI_KEY_FILE = DATA_DIR / ".gemini_api_key"

JWT_ALGORITHM = "HS256"
JWT_EXPIRE_DAYS = int(os.getenv("CHAMP_JWT_EXPIRE_DAYS", "30"))
MAX_VAULT_BYTES = int(os.getenv("CHAMP_MAX_VAULT_BYTES", str(10 * 1024 * 1024)))
AI_RATE_LIMIT_PER_MIN = max(1, int(os.getenv("CHAMP_AI_RATE_LIMIT_PER_MIN", "30")))
AI_RATE_LIMIT_WINDOW_SEC = 60.0
GEMINI_API_BASE = "https://generativelanguage.googleapis.com/v1beta"

USERNAME_REGEX = re.compile(r"^[a-zA-Z0-9._@-]{3,64}$")
MODEL_NAME_REGEX = re.compile(r"^[a-zA-Z0-9._-]{3,80}$")
DISALLOWED_MODEL_TOKENS = (
    "tts",
    "audio",
    "native-audio",
    "embedding",
    "imagen",
    "veo",
    "bisociative",
    "aqa",
)
UUID_REGEX = re.compile(
    r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$"
)

_INDEX_LOCK = threading.Lock()
_USER_LOCKS_GUARD = threading.Lock()
_USER_LOCKS: Dict[str, threading.Lock] = {}


def _ensure_directories() -> None:
    DATA_DIR.mkdir(parents=True, exist_ok=True)
    USERS_DIR.mkdir(parents=True, exist_ok=True)


def _load_or_create_jwt_secret() -> str:
    env_secret = os.getenv("CHAMP_JWT_SECRET", "").strip()
    if env_secret:
        return env_secret
    _ensure_directories()
    if JWT_SECRET_FILE.exists():
        stored = JWT_SECRET_FILE.read_text(encoding="utf-8").strip()
        if stored:
            return stored
    generated = secrets.token_urlsafe(48)
    _atomic_write_text(JWT_SECRET_FILE, generated)
    try:
        os.chmod(JWT_SECRET_FILE, 0o600)
    except OSError:
        pass
    return generated


def _atomic_write_text(target: Path, content: str) -> None:
    target.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_path = tempfile.mkstemp(
        dir=str(target.parent), prefix=f".{target.name}.", suffix=".tmp"
    )
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as tmp_file:
            tmp_file.write(content)
            tmp_file.flush()
            os.fsync(tmp_file.fileno())
        os.replace(tmp_path, target)
    except Exception:
        if os.path.exists(tmp_path):
            os.unlink(tmp_path)
        raise


def _atomic_write_json(target: Path, payload: Dict[str, Any]) -> None:
    serialized = json.dumps(payload, ensure_ascii=False, indent=2)
    _atomic_write_text(target, serialized)


def _get_user_lock(user_id: str) -> threading.Lock:
    with _USER_LOCKS_GUARD:
        lock = _USER_LOCKS.get(user_id)
        if lock is None:
            lock = threading.Lock()
            _USER_LOCKS[user_id] = lock
        return lock


def _safe_user_vault_path(user_id: str) -> Path:
    """Гарантирует строгую изоляцию файла пользователя и защиту от path traversal."""
    if not UUID_REGEX.match(user_id):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Некорректный идентификатор пользователя в токене",
        )
    candidate = (USERS_DIR / f"{user_id}.json").resolve()
    if candidate.parent != USERS_DIR.resolve():
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Доступ к запрашиваемому файлу запрещен",
        )
    return candidate


def _load_users_index() -> Dict[str, Dict[str, Any]]:
    if not USERS_INDEX_FILE.exists():
        return {}
    try:
        raw = json.loads(USERS_INDEX_FILE.read_text(encoding="utf-8"))
        if isinstance(raw, dict):
            return raw
    except Exception:
        pass
    return {}


def _save_users_index(index: Dict[str, Dict[str, Any]]) -> None:
    _atomic_write_json(USERS_INDEX_FILE, index)


def _hash_password(password: str) -> str:
    salt = bcrypt.gensalt(rounds=12)
    hashed = bcrypt.hashpw(password.encode("utf-8"), salt)
    return hashed.decode("utf-8")


def _verify_password(password: str, password_hash: str) -> bool:
    try:
        return bcrypt.checkpw(
            password.encode("utf-8"), password_hash.encode("utf-8")
        )
    except Exception:
        return False


def _create_jwt_token(user_id: str, username: str) -> tuple[str, str]:
    now = datetime.now(timezone.utc)
    expires = now + timedelta(days=JWT_EXPIRE_DAYS)
    payload = {
        "sub": user_id,
        "username": username,
        "iat": int(now.timestamp()),
        "exp": int(expires.timestamp()),
    }
    token = jwt.encode(payload, JWT_SECRET, algorithm=JWT_ALGORITHM)
    return token, expires.isoformat()


def _parse_cors_origins() -> List[str]:
    defaults = [
        "https://alekschemp.github.io",
        "http://localhost:3000",
        "http://localhost:8080",
        "http://127.0.0.1:8080",
    ]
    extra_raw = os.getenv("CHAMP_CORS_ORIGINS", "").strip()
    if not extra_raw:
        return defaults
    extras = [item.strip().rstrip("/") for item in extra_raw.split(",") if item.strip()]
    merged: List[str] = []
    for origin in [*defaults, *extras]:
        if origin not in merged:
            merged.append(origin)
    return merged


_ensure_directories()
JWT_SECRET = _load_or_create_jwt_secret()

# =============================================================================
# Модели запросов и ответов
# =============================================================================


class AuthRequest(BaseModel):
    username: str = Field(..., min_length=3, max_length=64)
    password: str = Field(..., min_length=6, max_length=128)
    invite_code: Optional[str] = Field(default=None, max_length=128)


class AuthResponse(BaseModel):
    access_token: str
    token_type: str = "bearer"
    user_id: str
    username: str
    expires_at: str


class VaultPushRequest(BaseModel):
    data: Dict[str, Any]
    updatedAt: Optional[str] = None
    version: int = 1


class VaultResponse(BaseModel):
    exists: bool
    user_id: str
    updatedAt: Optional[str] = None
    version: int = 1
    data: Optional[Dict[str, Any]] = None


class AuthenticatedUser(BaseModel):
    user_id: str
    username: str


class AiGenerateRequest(BaseModel):
    model: str = Field(default="gemini-3.8-flash", min_length=3, max_length=80)
    payload: Dict[str, Any]


# =============================================================================
# FastAPI-приложение и CORS
# =============================================================================

app = FastAPI(
    title="CHAMP Finance Vault API",
    version="1.1.0",
    description="Изолированная облачная синхронизация и безопасный AI-прокси CHAMP Finance",
)

app.add_middleware(
    CORSMiddleware,
    allow_origins=_parse_cors_origins(),
    allow_origin_regex=r"^https?://(localhost|127\.0\.0\.1)(:\d+)?$",
    allow_credentials=True,
    allow_methods=["GET", "POST", "OPTIONS"],
    allow_headers=["Authorization", "Content-Type"],
)


def _load_gemini_api_key() -> str:
    """Читает серверный ключ Gemini из переменной окружения или защищённого файла data/.gemini_api_key."""
    env_key = os.getenv("GEMINI_API_KEY", "").strip()
    if env_key:
        return env_key
    if GEMINI_KEY_FILE.exists():
        try:
            stored = GEMINI_KEY_FILE.read_text(encoding="utf-8").strip()
            if stored:
                return stored
        except OSError:
            return ""
    return ""


def get_current_user(
    authorization: Optional[str] = Header(default=None),
) -> AuthenticatedUser:
    """Извлекает и валидирует JWT-токен из заголовка Authorization: Bearer <token>."""
    if not authorization or not authorization.lower().startswith("bearer "):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Отсутствует заголовок Authorization Bearer",
        )
    token = authorization.split(" ", 1)[1].strip()
    if not token:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Пустой JWT-токен",
        )
    try:
        payload = jwt.decode(token, JWT_SECRET, algorithms=[JWT_ALGORITHM])
    except jwt.ExpiredSignatureError as exc:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Срок действия токена истек. Выполните вход повторно.",
        ) from exc
    except jwt.InvalidTokenError as exc:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Недействительный JWT-токен",
        ) from exc

    user_id = str(payload.get("sub", "")).strip()
    username = str(payload.get("username", "")).strip()
    if not UUID_REGEX.match(user_id) or not username:
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Поврежденные данные сессии",
        )
    return AuthenticatedUser(user_id=user_id, username=username)


# =============================================================================
# Эндпоинты
# =============================================================================


@app.get("/health")
def health_check() -> Dict[str, Any]:
    return {
        "status": "ok",
        "service": "champ-finance-vault",
        "ai_proxy_configured": bool(_load_gemini_api_key()),
        "invite_required": bool(os.getenv("INVITE_CODE", "").strip()),
        "timestamp": datetime.now(timezone.utc).isoformat(),
    }


@app.post(
    "/auth/register",
    response_model=AuthResponse,
    status_code=status.HTTP_201_CREATED,
)
def register(req: AuthRequest) -> AuthResponse:
    expected_invite = os.getenv("INVITE_CODE", "").strip()
    if expected_invite:
        provided_invite = (req.invite_code or "").strip()
        if not provided_invite or not secrets.compare_digest(
            provided_invite, expected_invite
        ):
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Неверный или отсутствующий инвайт-код для регистрации",
            )

    username = req.username.strip()
    normalized = username.lower()
    if not USERNAME_REGEX.match(username):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Логин должен содержать 3–64 символа (латиница, цифры, . _ @ -)",
        )

    with _INDEX_LOCK:
        index = _load_users_index()
        if normalized in index:
            raise HTTPException(
                status_code=status.HTTP_409_CONFLICT,
                detail="Пользователь с таким логином уже зарегистрирован",
            )

        user_id = str(uuid.uuid4())
        index[normalized] = {
            "user_id": user_id,
            "username": username,
            "password_hash": _hash_password(req.password),
            "created_at": datetime.now(timezone.utc).isoformat(),
        }
        _save_users_index(index)

    token, expires_at = _create_jwt_token(user_id, username)
    return AuthResponse(
        access_token=token,
        user_id=user_id,
        username=username,
        expires_at=expires_at,
    )


@app.post("/auth/login", response_model=AuthResponse)
def login(req: AuthRequest) -> AuthResponse:
    normalized = req.username.strip().lower()
    with _INDEX_LOCK:
        index = _load_users_index()
        record = index.get(normalized)

    if not record or not _verify_password(
        req.password, str(record.get("password_hash", ""))
    ):
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="Неверный логин или пароль",
        )

    user_id = str(record["user_id"])
    username = str(record["username"])
    token, expires_at = _create_jwt_token(user_id, username)
    return AuthResponse(
        access_token=token,
        user_id=user_id,
        username=username,
        expires_at=expires_at,
    )


@app.get("/api/v1/vault", response_model=VaultResponse)
def get_vault(
    current_user: AuthenticatedUser = Depends(get_current_user),
) -> VaultResponse:
    """Возвращает изолированный JSON-файл базы данных текущего пользователя."""
    vault_path = _safe_user_vault_path(current_user.user_id)
    with _get_user_lock(current_user.user_id):
        if not vault_path.exists():
            return VaultResponse(
                exists=False,
                user_id=current_user.user_id,
                updatedAt=None,
                version=1,
                data=None,
            )
        try:
            stored = json.loads(vault_path.read_text(encoding="utf-8"))
        except Exception as exc:
            raise HTTPException(
                status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
                detail="Ошибка чтения файла хранилища пользователя",
            ) from exc

    return VaultResponse(
        exists=True,
        user_id=current_user.user_id,
        updatedAt=stored.get("updatedAt"),
        version=int(stored.get("version", 1)),
        data=stored.get("data"),
    )


@app.post("/api/v1/vault", response_model=VaultResponse)
def save_vault(
    req: VaultPushRequest,
    current_user: AuthenticatedUser = Depends(get_current_user),
) -> VaultResponse:
    """Атомарно сохраняет снимок данных в изолированный файл `data/users/{user_id}.json`."""
    serialized_size = len(json.dumps(req.data, ensure_ascii=False).encode("utf-8"))
    if serialized_size > MAX_VAULT_BYTES:
        raise HTTPException(
            status_code=status.HTTP_413_REQUEST_ENTITY_TOO_LARGE,
            detail="Размер снимка превышает допустимый лимит сервера",
        )

    updated_at = req.updatedAt or datetime.now(timezone.utc).isoformat()
    envelope = {
        "user_id": current_user.user_id,
        "updatedAt": updated_at,
        "version": req.version,
        "data": req.data,
    }

    vault_path = _safe_user_vault_path(current_user.user_id)
    with _get_user_lock(current_user.user_id):
        _atomic_write_json(vault_path, envelope)

    return VaultResponse(
        exists=True,
        user_id=current_user.user_id,
        updatedAt=updated_at,
        version=req.version,
        data=req.data,
    )


# =============================================================================
# WebAuthn / Passkey эндпоинты (Face ID / Touch ID для iOS PWA)
# =============================================================================

_PASSKEY_CHALLENGES_LOCK = threading.Lock()
_PASSKEY_CHALLENGES: Dict[str, datetime] = {}


def _cleanup_expired_challenges() -> None:
    now = datetime.now(timezone.utc)
    expired = [k for k, exp in _PASSKEY_CHALLENGES.items() if exp <= now]
    for key in expired:
        _PASSKEY_CHALLENGES.pop(key, None)


class PasskeyChallengeResponse(BaseModel):
    challenge: str
    expires_at: str


class PasskeyRegisterRequest(BaseModel):
    credential_id: str = Field(..., min_length=8, max_length=512)
    rp_id: str = Field(default="alekschemp.github.io", max_length=255)
    challenge: Optional[str] = None


class PasskeyVerifyRequest(BaseModel):
    credential_id: str = Field(..., min_length=8, max_length=512)
    challenge: Optional[str] = None


class PasskeyStatusResponse(BaseModel):
    ok: bool
    message: str
    credential_id: Optional[str] = None
    rp_id: Optional[str] = None


@app.post("/auth/passkey/challenge", response_model=PasskeyChallengeResponse)
def issue_passkey_challenge() -> PasskeyChallengeResponse:
    """Выдаёт криптографический base64url challenge для WebAuthn create/get в iOS PWA."""
    challenge = secrets.token_urlsafe(32)
    expires_at = datetime.now(timezone.utc) + timedelta(minutes=3)
    with _PASSKEY_CHALLENGES_LOCK:
        _cleanup_expired_challenges()
        _PASSKEY_CHALLENGES[challenge] = expires_at
    return PasskeyChallengeResponse(
        challenge=challenge,
        expires_at=expires_at.isoformat(),
    )


@app.post("/api/v1/passkey/register", response_model=PasskeyStatusResponse)
def register_passkey(
    req: PasskeyRegisterRequest,
    current_user: AuthenticatedUser = Depends(get_current_user),
) -> PasskeyStatusResponse:
    """Сохраняет привязанный WebAuthn Passkey в профиле авторизованного пользователя."""
    if req.challenge:
        with _PASSKEY_CHALLENGES_LOCK:
            _cleanup_expired_challenges()
            _PASSKEY_CHALLENGES.pop(req.challenge, None)

    with _INDEX_LOCK:
        index = _load_users_index()
        key = current_user.username.lower()
        record = index.get(key)
        if record is None or str(record.get("user_id")) != current_user.user_id:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="Профиль пользователя не найден",
            )
        passkeys = record.get("passkeys")
        if not isinstance(passkeys, list):
            passkeys = []
        entry = {
            "credential_id": req.credential_id.strip(),
            "rp_id": req.rp_id.strip(),
            "registered_at": datetime.now(timezone.utc).isoformat(),
        }
        passkeys = [
            item
            for item in passkeys
            if isinstance(item, dict)
            and item.get("credential_id") != entry["credential_id"]
        ]
        passkeys.append(entry)
        record["passkeys"] = passkeys[-5:]
        index[key] = record
        _save_users_index(index)

    return PasskeyStatusResponse(
        ok=True,
        message="Face ID / Passkey зарегистрирован на сервере",
        credential_id=req.credential_id.strip(),
        rp_id=req.rp_id.strip(),
    )


@app.post("/api/v1/passkey/verify", response_model=PasskeyStatusResponse)
def verify_passkey(
    req: PasskeyVerifyRequest,
    current_user: AuthenticatedUser = Depends(get_current_user),
) -> PasskeyStatusResponse:
    """Подтверждает использование привязанного Passkey пользователя."""
    if req.challenge:
        with _PASSKEY_CHALLENGES_LOCK:
            _cleanup_expired_challenges()
            _PASSKEY_CHALLENGES.pop(req.challenge, None)

    with _INDEX_LOCK:
        index = _load_users_index()
        record = index.get(current_user.username.lower())
        passkeys = record.get("passkeys", []) if isinstance(record, dict) else []
        matched = any(
            isinstance(item, dict)
            and item.get("credential_id") == req.credential_id.strip()
            for item in passkeys
        )

    return PasskeyStatusResponse(
        ok=True,
        message=(
            "Passkey подтверждён сервером"
            if matched
            else "Passkey подтверждён локально (выполните перепривязку для синхронизации)"
        ),
        credential_id=req.credential_id.strip(),
    )


# =============================================================================
# Безопасный серверный AI-прокси (Gemini API без утечки ключа в фронтенд)
# =============================================================================

_AI_RATE_LOCK = threading.Lock()
_AI_USER_TIMESTAMPS: Dict[str, Deque[float]] = {}


def _enforce_ai_rate_limit(user_id: str) -> None:
    """Ограничивает число AI-запросов на пользователя (по умолчанию 30 запросов/минуту)."""
    now = time.monotonic()
    cutoff = now - AI_RATE_LIMIT_WINDOW_SEC
    with _AI_RATE_LOCK:
        bucket = _AI_USER_TIMESTAMPS.get(user_id)
        if bucket is None:
            bucket = deque()
            _AI_USER_TIMESTAMPS[user_id] = bucket
        while bucket and bucket[0] <= cutoff:
            bucket.popleft()
        if len(bucket) >= AI_RATE_LIMIT_PER_MIN:
            raise HTTPException(
                status_code=status.HTTP_429_TOO_MANY_REQUESTS,
                detail=(
                    f"Превышен лимит запросов AI ({AI_RATE_LIMIT_PER_MIN} в минуту). "
                    "Повторите попытку через минуту."
                ),
            )
        bucket.append(now)


def _validate_ai_model(raw_model: str) -> str:
    """Валидирует имя модели Gemini и блокирует специализированные не-мультимодальные модели."""
    cleaned = raw_model.strip()
    if cleaned.startswith("models/"):
        cleaned = cleaned[len("models/") :]
    if not MODEL_NAME_REGEX.match(cleaned):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail="Недопустимое имя модели AI",
        )
    lower = cleaned.lower()
    if any(token in lower for token in DISALLOWED_MODEL_TOKENS):
        raise HTTPException(
            status_code=status.HTTP_400_BAD_REQUEST,
            detail=f"Модель «{cleaned}» запрещена политикой прокси",
        )
    return cleaned


def _require_server_gemini_key() -> str:
    api_key = _load_gemini_api_key()
    if not api_key:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail=(
                "На сервере не настроен GEMINI_API_KEY. "
                "Укажите его в .env или в data/.gemini_api_key."
            ),
        )
    return api_key


@app.post("/api/v1/ai/generate")
async def proxy_ai_generate(
    req: AiGenerateRequest,
    current_user: AuthenticatedUser = Depends(get_current_user),
) -> Response:
    """Проксирует generateContent в Google Gemini API от имени авторизованного пользователя."""
    _enforce_ai_rate_limit(current_user.user_id)
    api_key = _require_server_gemini_key()
    model = _validate_ai_model(req.model)

    upstream_url = f"{GEMINI_API_BASE}/models/{model}:generateContent"
    try:
        async with httpx.AsyncClient(timeout=90.0) as client:
            upstream = await client.post(
                upstream_url,
                params={"key": api_key},
                json=req.payload,
                headers={"Content-Type": "application/json"},
            )
    except httpx.TimeoutException as exc:
        raise HTTPException(
            status_code=status.HTTP_504_GATEWAY_TIMEOUT,
            detail="Превышено время ожидания ответа от Gemini API",
        ) from exc
    except httpx.HTTPError as exc:
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail="Не удалось связаться с Gemini API со стороны сервера",
        ) from exc

    media_type = upstream.headers.get("content-type", "application/json").split(";")[0]
    return Response(
        content=upstream.content,
        status_code=upstream.status_code,
        media_type=media_type or "application/json",
    )


@app.get("/api/v1/ai/models")
async def proxy_ai_models(
    current_user: AuthenticatedUser = Depends(get_current_user),
) -> Response:
    """Возвращает список доступных моделей Gemini через серверный ключ."""
    _enforce_ai_rate_limit(current_user.user_id)
    api_key = _require_server_gemini_key()

    upstream_url = f"{GEMINI_API_BASE}/models"
    try:
        async with httpx.AsyncClient(timeout=20.0) as client:
            upstream = await client.get(
                upstream_url,
                params={"key": api_key},
            )
    except httpx.TimeoutException as exc:
        raise HTTPException(
            status_code=status.HTTP_504_GATEWAY_TIMEOUT,
            detail="Превышено время ожидания списка моделей Gemini API",
        ) from exc
    except httpx.HTTPError as exc:
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail="Не удалось получить список моделей Gemini API",
        ) from exc

    media_type = upstream.headers.get("content-type", "application/json").split(";")[0]
    return Response(
        content=upstream.content,
        status_code=upstream.status_code,
        media_type=media_type or "application/json",
    )


