# Задание 5. Управление трафиком с Istio

## 1. Подготовка окружения

Используется тот же Minikube и Go REST-сервис из task4. Не удаляйте кластер
и не пересоздавайте Docker Compose предыдущих заданий. Задание 5 обновляет
существующий **stateless** Helm release booking-service в namespace default
на две версии. Исходники и результаты task4 остаются неизменными.

На macOS (если istioctl ещё не установлен):

```bash
brew install istioctl
istioctl version --remote=false
minikube status
kubectl --context minikube get nodes
kubectl config use-context minikube
```

Используйте версию Istio, поддерживающую используемый Kubernetes
(для Kubernetes 1.35 подходят поддерживаемые Istio 1.31 и 1.32 на декабрь 2026).
Профиль demo требует свободной памяти. Если Docker Desktop испытывает
дефицит ресурсов, остановите только ненужные контейнеры заданий 1–3,
не удаляя данные, и проверьте доступную память.

```bash
istioctl install --set profile=demo -y
kubectl label namespace default istio-injection=enabled --overwrite
kubectl get pods -n istio-system
```

Дождитесь готовности istiod и istio-ingressgateway. EXTERNAL-IP в состоянии
pending для Minikube не мешает проверке: используется port-forward.

## 2. Развёртывание

Все следующие команды выполняются из tasks/task5.

```bash
chmod +x ./*.sh scripts/*.sh
./deploy.sh
```

Скрипт собирает образы booking-service:task5-v1 и booking-service:task5-v2,
выполняет unit/smoke tests из task4 и новые тесты версии, загружает образы
в Minikube, проверяет Helm и обновляет release booking-service. В одном чарте
два Deployment (booking-service-v1 и booking-service-v2), один ClusterIP.
Инъекция создаёт istio-proxy у обеих версий. Применяются четыре
манифеста из istio/: Gateway, DestinationRule, VirtualService, EnvoyFilter.

```bash
kubectl get pods -l app=booking-service -L version
kubectl get svc booking-service
```

Ожидаются две готовые версии (обычно READY 2/2: приложение и Envoy).
Старая одиночная deployment booking-service из task4 заменяется двумя.
Для ручной проверки из второго терминала:

```bash
kubectl -n istio-system port-forward svc/istio-ingressgateway 19090:80
```

```bash
curl -i -H 'Host: booking-service.default.svc.cluster.local' http://localhost:19090/ping
curl -i -H 'Host: booking-service.default.svc.cluster.local' \
  -H 'X-Feature-Enabled: true' http://localhost:19090/feature
```

После ручной проверки остановите port-forward (Ctrl+C). Проверочные скрипты
сами поднимают и завершают свой port-forward. Порт 19090 выбран, чтобы
не конфликтовать с gRPC task2 на 9090. Другой порт: LOCAL_PORT=19091 ./run-checks.sh.

## 3. Архитектура и проверяемое поведение

| Маршрут | Результат |
|---|---|
| Обычный /ping | примерно 90% v1, 10% v2; всегда тело pong |
| X-Feature-Enabled: true | 100% v2 |
| /feature при направлении в v2 | Feature X is enabled! |
| /failover без feature header | v1 возвращает 503, Envoy повторяет запрос к v2 |
| Обычный /ping после scale v1=0 | 100% v2 |

Ответ приложения содержит X-Booking-Version: v1 или v2. Версия v2 включает
функцию скидки из task4. В обычном канареечном трафике часть пользователей
тоже попадает на v2; заголовок принудительно направляет запрос на v2.

### Canary и fallback

Вместо ошибочной схемы «два одинаковых match» или retry в строгом subset v1,
DestinationRule создаёт primary pool v1-with-fallback, содержащий endpoints
обеих версий (failover-pool=booking). Приоритет failoverPriority: ["version=v1"]
ставит v1 в высший приоритет, v2 в резервный. При здоровых endpoint 90%
направляется в primary pool, где обслуживает v1, а 10% — прямо в v2.

Outlier detection исключает endpoint после 5xx; если v1 отсутствует или
исключён, primary pool продолжает обслуживаться v2. Envoy retry
с retryRemoteLocalities и retryIgnorePreviousHosts позволяет перейти к
резервному приоритету при неудачной попытке.

Retry (до 3 повторов, 2s на попытку, 10s общий timeout) задаётся в
VirtualService.http[].retries. DestinationRule задаёт connectionPool,
maxRetries (ограничение одновременных retry) и outlierDetection.
Это корректная реализация API Istio: поле retries в DestinationRule отсутствует.

Тестовый endpoint /failover включён только для этого учебного окружения,
ENABLE_TEST_FAILURE=true. v1 отвечает 503, v2 — 200/pong. Обычный /ping и
бизнес-логика расчёта не изменены. Correlation ID из одного запроса
фиксируется в логах приложения на обеих версиях и доказывает retry.
В реальном production отключить ENABLE_TEST_FAILURE.

### Feature flag через EnvoyFilter

Lua-фильтр на ingressgateway (и outbound sidecar для booking-service)
удаляет пользовательский внутренний x-hotelio-feature-route. Если
X-Feature-Enabled: true, он выставляет внутренний заголовок и очищает
route cache. VirtualService сначала проверяет именно этот заголовок и
направляет 100% на v2. Обычный пользовательский x-hotelio-feature-route
сам по себе не позволяет обойти canary.

## 4. Выполнить обязательные проверки

```bash
./run-checks.sh
```

Команда последовательно выполняет и сохраняет фактические логи:

1. check-istio.sh — версия Istio, label namespace, оба pod с istio-proxy,
   статус gateway, Service и список ресурсов mesh;
2. check-canary.sh — 200 независимых запросов, фактический процент v1/v2,
   проверка HTTP 200 и pong. 90/10 — вероятностные веса, допустимая
   доля v2 в выборке 4–16%; при пограничной выборке можно повторить
   CANARY_REQUESTS=500 ./run-checks.sh;
3. check-feature-flag.sh — 20/20 запросов с заголовком на v2, проверка
   /feature и расчёта скидки, проверка очистки подставного внутреннего
   заголовка;
4. check-fallback.sh — первый запрос получает HTTP 503 от v1 и HTTP 200
   от v2 через retry (одинаковый correlation ID в логах обоих pod);
   затем scale v1=0, проверка 30/30 ответов v2 и восстановление v1.
   Скрипт именно останавливает pod, а не просто проверяет ошибку curl.
   При ошибке старается восстановить v1 через trap.

Если проверка завершилась ошибкой — посмотрите соответствующий .log.
Не заменяйте результат ожидаемыми строками. При недавно выполненном тесте
503 endpoint может оставаться исключённым до baseEjectionTime, поэтому
перед повторной диагностикой дождитесь восстановления (или повторите
./deploy.sh, который создаст новые pod). Если прервали скрипт принудительно:

```bash
kubectl scale deployment/booking-service-v1 --replicas=1
kubectl rollout status deployment/booking-service-v1
```

Дополнительно можно запустить перенесённый CI/CD pipeline:

```bash
gitlab-ci-local build test deploy tag
```

Он выполнит те же сборку, тесты, deploy и run-checks с сохранением логов.

## 5. Структура для сдачи

```text
tasks/task5/results/
├── report.md
├── values-v1.yaml
├── values-v2.yaml
├── virtual-service.yaml
├── destination-rule.yaml
├── envoy-filter.yaml
├── check-istio.log
├── check-canary.log
├── check-fallback.log
└── check-feature-flag.log
```

Первые 6 файлов поставляются в архиве. Последние 4 — реальные логи,
создаются командой ./run-checks.sh. Скриншоты необязательны: условие
разрешает логи или скриншоты. Сдаём ровно 10 файлов. Gateway находится
в исходниках istio/gateway.yaml. Копии манифестов в results обновляет
collect-results.sh, поэтому они совпадают с исходниками.

```bash
ls -la results
git add .
git commit -m "Implement task5 Istio traffic management and checks"
git push origin sprint2
```

## 6. Возвращение к Task4 (если потребуется)

Не нужно для сдачи задания 5. Удалить только Istio-маршруты данного сервиса,
сохранить установку Istio и вернуть старый Helm release из task4:

```bash
kubectl delete -f istio/envoy-filter.yaml -f istio/virtual-service.yaml \
  -f istio/destination-rule.yaml -f istio/gateway.yaml --ignore-not-found
kubectl label namespace default istio-injection-
cd ../task4
./run-checks.sh
```

Изменение label default повлияет на будущие pod этот namespace; выполнять
только в своём учебном кластере. Удалять весь Minikube не требуется.

## Справочная документация

- https://istio.io/latest/docs/reference/config/networking/virtual-service/#HTTPRetry
- https://istio.io/latest/docs/reference/config/networking/destination-rule/#LocalityLoadBalancerSetting
- https://istio.io/latest/docs/reference/config/networking/envoy-filter/
