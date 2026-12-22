# Задание 1. План миграции

```bash
docker network inspect hotelio-net >/dev/null 2>&1 || docker network create hotelio-net
cd tasks/task1
docker compose up -d monolith-db
docker exec hotelio-db pg_isready -U hotelio -d hotelio
```

После `accepting connections`:

```bash
docker compose up -d --build monolith
docker compose ps
curl -i http://localhost:8084/api/bookings
```

Результаты: [ADR и диаграммы](results/ADR-001-strangler-migration.md), [лог регрессии](results/test-log.txt).
