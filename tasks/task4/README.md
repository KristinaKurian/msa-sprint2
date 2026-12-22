# Задание 4. Автоматизация развёртывания и тестирования

## 1. Окружение

Понадобятся Docker с запущенным daemon (на macOS — Docker Desktop), Minikube,
kubectl, Helm, Git, curl, Node.js/npm и gitlab-ci-local.

```bash
docker version
minikube version
helm version
kubectl version --client
node -v
npm -v
npm install -g gitlab-ci-local
gitlab-ci-local --version
minikube start --driver=docker
kubectl --context minikube get nodes
```

## 2. Сервис

| Метод | Путь | Поведение |
|---|---|---|
| GET | /ping | HTTP 200, pong; обе Kubernetes-пробы |
| GET | /health | HTTP 200, ok; Docker HEALTHCHECK |
| GET | /ready | HTTP 200, ready; сервис без внешних зависимостей |
| GET | /bookings/quote | Расчёт стоимости бронирования: check_in, check_out, rooms |
| GET | /feature | HTTP 200 при ENABLE_FEATURE_X=true, иначе 404 |

Для отдельной сборки:

```bash
docker build -t booking-service:task4-local booking-service
docker run --rm -p 8080:8080 -e ENABLE_FEATURE_X=true booking-service:task4-local
```

Во втором терминале:

```bash
curl -i http://localhost:8080/ping
curl -i http://localhost:8080/health
curl -i http://localhost:8080/ready
curl -sS 'http://localhost:8080/bookings/quote?check_in=2027-01-10&check_out=2027-01-12&rooms=2'
curl -i http://localhost:8080/feature
```

Остановите этот контейнер до проверки Kubernetes, если он занял порт 8080.

## 3. Helm

| Параметр | staging | prod |
|---|---|---|
| replicaCount | 1 | 2 |
| ENABLE_FEATURE_X | true | false |
| APP_ENV | staging | prod |
| CPU requests / limits | 50m / 200m | 100m / 500m |
| Memory requests / limits | 32Mi / 96Mi | 64Mi / 128Mi |
| image.name:tag | booking-service:task4-local | booking-service:task4-local |
| image.pullPolicy | Never | Never |

Оба набора values предназначены для проверки в Minikube без внешнего registry.

```bash
helm lint helm/booking-service -f helm/booking-service/values-staging.yaml
helm lint helm/booking-service -f helm/booking-service/values-prod.yaml
helm template booking-service helm/booking-service -f helm/booking-service/values-staging.yaml
helm template booking-service helm/booking-service -f helm/booking-service/values-prod.yaml
```

