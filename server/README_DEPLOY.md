# Развёртывание CHAMP Finance Vault API на DigitalOcean Droplet (Ubuntu)

Этот каталог содержит автономный API-сервер синхронизации **CHAMP Finance** на базе **FastAPI + Uvicorn** с:
- авторизацией `POST /auth/register` и `POST /auth/login` (`bcrypt` + JWT `HS256`);
- строгой изоляцией данных: для каждого пользователя хранится отдельный файл `server/data/users/{user_id}.json`;
- проверкой JWT при каждом запросе к `GET /api/v1/vault` и `POST /api/v1/vault`;
- настроенными CORS-заголовками для iPhone PWA (`https://alekschemp.github.io`) и локальной разработки.

---

## 1. Подготовка DigitalOcean Droplet (Ubuntu 22.04 / 24.04)

Подключитесь к Droplet по SSH и установите Docker + Docker Compose:

```bash
ssh root@YOUR_DROPLET_IP

apt update && apt upgrade -y
apt install -y ca-certificates curl git ufw

# Установка Docker (официальный скрипт)
curl -fsSL https://get.docker.com | sh

# Откройте порты SSH, HTTP и HTTPS в фаерволе
ufw allow OpenSSH
ufw allow 80/tcp
ufw allow 443/tcp
ufw --force enable
```

---

## 2. Загрузка репозитория и настройка `.env`

```bash
git clone https://github.com/ALEKSCHEMP/CHAMP-Finance.git /opt/champ-finance
cd /opt/champ-finance/server

# Создайте .env с уникальным JWT-секретом, вашим доменом, ключом Gemini AI и опциональным инвайт-кодом
cat <<EOF > .env
CHAMP_JWT_SECRET=$(openssl rand -hex 32)
CHAMP_DOMAIN=api.yourdomain.com
# Серверный ключ Google AI Studio для встроенного CHAMP AI (пользователям не нужно вводить ключ на телефонах):
GEMINI_API_KEY=your_gemini_api_key_here
# Опционально: ограничить регистрацию только для тех, кто знает код (оставьте пустым для открытой регистрации):
INVITE_CODE=
CHAMP_AI_RATE_LIMIT_PER_MIN=30
EOF

chmod 600 .env
```

> **Альтернатива для `GEMINI_API_KEY`:** ключ можно сохранить в файл `/opt/champ-finance/server/data/.gemini_api_key` (`chmod 600`) — сервер подхватит его автоматически без перезаписи `.env`.
> Ключ никогда не передаётся на фронтенд: клиенты вызывают защищённые JWT-эндпоинты `POST /api/v1/ai/generate` и `GET /api/v1/ai/models` с лимитом 30 запросов/мин на пользователя.

---

## 3. Вариант A (рекомендуемый): запуск с автоматическим HTTPS через Caddy

Caddy сам выпустит и будет продлевать SSL-сертификат Let's Encrypt для `CHAMP_DOMAIN`:

```bash
cd /opt/champ-finance/server
docker compose --profile caddy up -d --build
```

Проверьте работу API:

```bash
curl -s https://api.yourdomain.com/health
# Ожидаемый ответ: {"status":"ok","service":"champ-finance-vault","timestamp":"..."}
```

---

## 4. Вариант B: запуск через Nginx + Certbot (если Nginx уже установлен на сервере)

1. Запустите только API-контейнер (он слушает `127.0.0.1:8000`):

```bash
cd /opt/champ-finance/server
docker compose up -d --build
```

2. Установите Nginx и Certbot:

```bash
apt install -y nginx certbot python3-certbot-nginx
```

3. Создайте конфигурацию `/etc/nginx/sites-available/champ-api`:

```nginx
server {
    listen 80;
    server_name api.yourdomain.com;

    client_max_body_size 12m;

    location / {
        proxy_pass http://127.0.0.1:8000;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
    }
}
```

4. Включите сайт и получите бесплатный SSL-сертификат:

```bash
ln -s /etc/nginx/sites-available/champ-api /etc/nginx/sites-enabled/
nginx -t && systemctl reload nginx
certbot --nginx -d api.yourdomain.com --non-interactive --agree-tos -m you@yourdomain.com --redirect
```

---

## 5. Подключение приложения CHAMP Finance (iPhone PWA / macOS / Android)

1. Откройте **CHAMP Finance**.
2. Нажмите на иконку **облака / сервера** в верхней шапке (или кнопку `{}` → **«Сервер DigitalOcean и Face ID»**).
3. Введите URL сервера: `https://api.yourdomain.com`.
4. Нажмите **«Регистрация»** (на первом устройстве), а на остальных устройствах — **«Войти»** с тем же логином и паролем.

---

## 6. Резервное копирование и обновление

- Все данные пользователей изолированы в каталоге `/opt/champ-finance/server/data/`:
  - `users_index.json` — таблица логинов и bcrypt-хешей паролей;
  - `users/{user_id}.json` — индивидуальный зашифрованный/изолированный снимок счетов, транзакций, целей и категорий каждого пользователя.
- Создать резервную копию:

```bash
tar -czf /root/champ-backup-$(date +%F).tar.gz -C /opt/champ-finance/server data
```

- Обновить сервер после `git push`:

```bash
cd /opt/champ-finance && git pull
cd /opt/champ-finance/server && docker compose --profile caddy up -d --build
```
