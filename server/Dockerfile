FROM python:3.12-slim

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    CHAMP_DATA_DIR=/app/data

WORKDIR /app

# Установка зависимостей сервера
COPY requirements.txt .
RUN pip install --no-cache-dir -r requirements.txt

# Копирование кода API и создание каталога изолированных баз пользователей
COPY main.py .
RUN mkdir -p /app/data/users && adduser --disabled-password --gecos "" champ && chown -R champ:champ /app

USER champ

EXPOSE 8000

CMD ["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8000", "--proxy-headers"]
