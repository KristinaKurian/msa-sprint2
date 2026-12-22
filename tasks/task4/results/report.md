# Задание 4. CI/CD и Kubernetes

Go REST-сервис собирается через Dockerfile. /ping используется в livenessProbe и readinessProbe; отдельные endpoints /health и /ready проверяются smoke-тестами. Service — ClusterIP, 80 → 8080.

| Настройка | Staging | Prod |
|---|---|---|
| replicaCount | 1 | 2 |
| ENABLE_FEATURE_X | true | false |
| CPU requests / limits | 50m / 200m | 100m / 500m |
| Memory requests / limits | 32Mi / 96Mi | 64Mi / 128Mi |

## Результат

- Все четыре стадии PASS; три Go unit-теста прошли.
- Feature=false: стоимость 20000 RUB, /feature HTTP 404. Feature=true: 18000 RUB, /feature HTTP 200.
- Deployment: 1/1 Running; Service ClusterIP 80/TCP.
- Внутрикластерный DNS и локальный curl /ping вернули pong.
