
```bash
docker network inspect hotelio-net >/dev/null 2>&1 || docker network create hotelio-net
# Если Task 1 запущен:
docker compose -f tasks/task1/docker-compose.yml down

cd tasks/task2
docker compose up -d --build
bash run-tests.sh
cd ../task3
docker compose up -d --build
docker compose ps
bash run-tests.sh
```
