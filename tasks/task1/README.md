## Запуск приложения

```bash
docker compose up -d monolith-db
docker exec hotelio-db pg_isready -U hotelio -d hotelio
```

После ответа `accepting connections`:

```bash
docker compose up -d --build monolith
```

Монолит запускается из готового JAR в `tasks/monolith/`. 

| Компонент | Адрес |
|---|---|
| REST API | http://localhost:8084 |
| PostgreSQL | localhost:5432 |

## Проверка работоспособности

```bash
docker compose ps
docker compose logs --tail=100 monolith
curl -i http://localhost:8084/api/bookings
```

Ожидаемый ответ API — HTTP 200.
